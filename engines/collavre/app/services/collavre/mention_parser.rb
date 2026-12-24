require "commonmarker"

module Collavre
  # Centralized mention parsing and resolution.
  # All @mention logic should go through this module so changes
  # to the mention format only need to be made in one place.
  module MentionParser
    # Characters allowed before @ in mentions (besides start-of-text)
    MENTION_PREFIX_CHARS = /[\s:.,;\n\r]/

    # The name part of a canonical mention. Spaces are allowed (agents are named
    # things like "GitHub PR Analyzer"), but line breaks are not: a lazy
    # "anything up to the next colon" would let a colon-free mention on one line
    # swallow the rest of the line plus the next line's "@", collapsing two
    # mentions into one unresolvable name. At signs remain valid because user
    # names have no corresponding model restriction.
    MENTION_NAME = /[^:\n\r]+?/

    # Canonical mention: @name: (with colon separator)
    # Matches at start of text or after whitespace/punctuation/newline
    MENTION_PATTERN = /(?:\A|(?<=#{MENTION_PREFIX_CHARS}))@(#{MENTION_NAME}):\s*/

    # Mention without colon: @name followed by whitespace (start-of-text only
    # to avoid false positives like email addresses). The name excludes ":" so
    # a canonical "@name:" is never also read as the loose name "name:".
    MENTION_LOOSE_PATTERN = /\A@([^:\s]+)\s+/

    # Scan pattern: finds all @name: mentions anywhere in text
    MENTION_SCAN_PATTERN = /(?:^|(?<=#{MENTION_PREFIX_CHARS}))@(#{MENTION_NAME}):/

    # A canonical mention occupying start-of-text, where the loose form would
    # otherwise also match and truncate the name at its first space.
    MENTION_CANONICAL_AT_START = /\A@#{MENTION_NAME}:/

    # Where a second mention starts inside one canonical match: "@A says, @B:"
    # refers to A but calls B.
    NESTED_MENTION = /(?<=#{MENTION_PREFIX_CHARS})@/

    QUOTED_LINE = /^[ \t]*>[^\n]*/

    CODE_MARKER = /`|~{3}/

    # Any "@" that could start a mention, however it is decorated ("**@Name").
    BARE_MENTION = /(?<![A-Za-z0-9_@])@(?=([^\n\r]{1,50}))/

    # Bounds the names one comment can add to the lookup in `unrouted`.
    MAX_BARE_MENTIONS = 10

    Unrouted = Data.define(:agent_ids, :unresolved_count)

    # Extract the first mentioned name from text (returns nil if no mention found)
    def self.extract_name(text)
      extract_all_names(text).first
    end

    # Extract all mentioned names from text, in the order they appear.
    def self.extract_all_names(text)
      name_candidates(text).map(&:last).uniq
    end

    # The names each mention may stand for, most complete first. The whole match
    # is kept beside the innermost name because a user name may itself contain
    # " @"; only the user table can tell the two apart.
    def self.name_candidates(text)
      return [] if text.blank?

      names = text.scan(MENTION_SCAN_PATTERN).flatten

      # The loose form only ever matches at start-of-text, so whatever it finds
      # precedes every canonical mention — unless a canonical one already owns
      # that position, in which case it has the more complete name.
      unless text.match?(MENTION_CANONICAL_AT_START)
        loose = text.match(MENTION_LOOSE_PATTERN)
        names.unshift(loose[1]) if loose
      end

      names.map { |name| [ name, name.split(NESTED_MENTION).last.to_s ].map(&:strip).reject(&:blank?).uniq }
           .reject(&:empty?)
    end
    private_class_method :name_candidates

    # Find a User by case-insensitive name match
    def self.find_user_by_name(name)
      return nil if name.blank?

      User.where("LOWER(name) = ?", name.strip.downcase).first
    end

    # Extract mention and resolve to a User in one step
    def self.resolve_user(text)
      resolve_all_users(text).first
    end

    # Resolve all mentioned users from text, in mention order.
    #
    # One lookup for the whole body, not one per name: a comment carries as many
    # mentions as its author typed, and this runs inside the synchronous
    # after-commit dispatch, so a per-name query would put the mention count
    # directly on the critical path. Order comes back from the mention list
    # rather than from the rows, which arrive in whatever order the database
    # picked.
    def self.resolve_all_users(text)
      candidates = name_candidates(text)
      users = users_by_name(candidates.flatten)

      candidates.filter_map { |names| first_match(names, users) }.uniq
    end

    # Ordered by id, and first-wins, so two names differing only in case
    # resolve to the same row find_user_by_name would have returned.
    def self.users_by_name(names)
      keys = names.map(&:downcase).uniq
      return {} if keys.empty?

      User.where("LOWER(name) IN (?)", keys).order(:id)
          .each_with_object({}) { |user, acc| acc[user.name.to_s.downcase] ||= user }
    end
    private_class_method :users_by_name

    def self.first_match(names, users)
      names.lazy.filter_map { |name| users[name.downcase] }.first
    end
    private_class_method :first_match

    # The users a message is addressed to. Names inside quotes and code are
    # context or samples, not recipients.
    def self.routing_users(text)
      resolve_all_users(routing_text(text))
    end

    # Mentions that read like a call but reach nobody: agents named without the
    # canonical "@name:" form, and called names that match no user.
    def self.unrouted(text)
      body = routing_text(text)
      calls = name_candidates(body)
      bare = bare_name_candidates(body)
      users = users_by_name((calls + bare).flatten)

      routed = calls.map { |names| first_match(names, users) }
      named = bare.filter_map { |names| first_match(names, users) }.uniq

      Unrouted.new(agent_ids: (named - routed).select(&:ai_user?).map(&:id), unresolved_count: routed.count(nil))
    end

    def self.routing_text(text)
      without_code(text.to_s.gsub(QUOTED_LINE, ""))
    end
    private_class_method :routing_text

    # Escapes, delimiter lengths and list nesting all decide where code ends, so
    # ask the Markdown parser: a wrong guess silently drops a real call.
    def self.without_code(text)
      return text unless text.match?(CODE_MARKER)

      source = text.gsub(/\r\n?/, "\n")
      kept = +""
      cursor = 0
      code_ranges(source).each do |range, replacement|
        kept << source.byteslice(cursor...range.begin) << replacement
        cursor = range.end
      end
      kept << source.byteslice(cursor..)
    rescue Commonmarker::NestingDepthExceededError
      text
    end
    private_class_method :without_code

    # Byte ranges, because that is how the parser counts columns.
    def self.code_ranges(source)
      line_starts = [ 0 ]
      source.each_line { |line| line_starts << line_starts.last + line.bytesize }

      ranges = []
      Commonmarker.parse(source).walk do |node|
        position = node.source_position
        if node.type == :code
          first = line_starts[position[:start_line] - 1] + position[:start_column] - 1
          last = line_starts[position[:end_line] - 1] + position[:end_column]
          # Inline code leaves a backtick behind so the text around it is not
          # joined into, or newly separated as, a mention.
          ranges << [ first...last, "`" ]
        elsif node.type == :code_block && node.fenced?
          ranges << [ line_starts[position[:start_line] - 1]...line_starts[position[:end_line]], "\n" ]
        end
      end
      ranges
    end
    private_class_method :code_ranges

    # Without a colon nothing marks where a name ends (Korean particles attach
    # directly to it), so every prefix is a candidate, longest first.
    def self.bare_name_candidates(text)
      text.scan(BARE_MENTION).flatten.first(MAX_BARE_MENTIONS).map do |rest|
        rest.length.downto(1)
            .reject { |length| rest[length - 1, 2].match?(/\A[A-Za-z0-9_]{2}\z/) }
            .map { |length| rest[0, length].strip }.reject(&:blank?).uniq
      end
    end
    private_class_method :bare_name_candidates

    # Strip self-mention prefix from text (both @name: and @name formats)
    def self.strip_self_mention(text, agent_name)
      return text if text.blank? || agent_name.blank?

      escaped = Regexp.escape(agent_name)
      text
        .sub(/\A@#{escaped}:\s*/i, "")
        .sub(/\A@#{escaped}\s+/i, "")
    end
  end
end
