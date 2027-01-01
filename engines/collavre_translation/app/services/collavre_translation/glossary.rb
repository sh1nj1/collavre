module CollavreTranslation
  # Compile once per request or job, including when a page renders many comments.
  class Glossary < ActiveSupport::CurrentAttributes
    attribute :entries, :matchers, :candidate_pattern

    # Leave postpositions and copulas outside the token for the translator.
    SUFFIX = /(?:
      에서|에게|으로|부터|까지|처럼|보다|이랑|이란|이며|이다|입니다|인가요|이죠|라고|란|라는|
      와|과|은|는|이|가|을|를|에|의|로|도|만|랑|죠|야|다|인|라면|라서|라|하고|인데|인가|이에요|예요|이지|이야|일|들|나
    ){0,3}/x

    def self.groups
      self.entries ||= TermLabel.order(:term_id, :id).pluck(:term_id, :locale, :word)
        .group_by(&:first).values.map { |rows| rows.to_h { |_id, locale, word| [ locale, word ] } }
    end

    def self.for_target(locale, source)
      self.matchers ||= {}
      matchers[[ locale, source ]] ||= Matcher.new(groups, locale, source)
    end

    def self.digest(content, html: false)
      return Digest::SHA256.hexdigest(content) if groups.empty?

      segments = HtmlTranslator.texts(content) if html
      text = html ? HtmlTranslator.segmented_text(segments).first : content
      # Avoid running language detection for every unrelated comment on a page.
      self.candidate_pattern ||= Regexp.union(groups.flat_map(&:values).uniq.map { |word| /#{Regexp.escape(word)}/i })
      return Digest::SHA256.hexdigest(content) unless candidate_pattern.match?(text)

      source = LanguageDetector.detect(html ? segments.join(" ") : content)
      parts = ProtectedContent.new(text).prose_parts
      matches = Translation::SUPPORTED_LOCALES.flat_map do |locale|
        matcher = for_target(locale, source)
        parts.flat_map { |part| matcher.matches(part) }.uniq.map { |match| [ locale, *match ] }
      end
      Digest::SHA256.hexdigest(matches.empty? ? content : [ content, matches ].to_json)
    end

    class Matcher
      def initialize(entries, locale, source)
        @terms = {}
        entries.each { |entry| register(entry, locale, source) }
        @terms.compact!
        words = @terms.keys.sort_by { |key| -key.length }.map do |key|
          word = Regexp.escape(key)
          suffix = SUFFIX if base(@terms[key].first) == "ko"
          if key.match?(/[\p{Han}\p{Hiragana}\p{Katakana}]/)
            /#{word}/i
          elsif source.nil? && key.match?(/\p{Latin}/)
            # With no reliable language, only trust a standalone Latin label.
            /\A[^\p{L}\p{N}_]*\K#{word}(?=#{suffix}[^\p{L}\p{N}_]*\z)/i
          else
            /(?<![[:alnum:]_])#{word}(?=#{suffix}(?![[:alnum:]_]))/i
          end
        end
        @pattern = Regexp.union(words)
      end

      def matches(text)
        text.scan(@pattern).uniq.map { |word| [ word, *@terms.fetch(word.downcase(:fold)) ] }
      end

      def replace(text)
        text.gsub(@pattern) { |word| yield(*@terms.fetch(word.downcase(:fold))) }
      end

      private

      def register(entry, locale, detected)
        target = entry[locale]
        return unless target

        entry.each do |source, word|
          # Detection rarely reports a region or script, so compare base languages.
          next if base(source) == base(locale) || (detected && base(detected) != base(source))

          key = word.downcase(:fold)
          # Leave ambiguous homographs to the provider.
          if @terms.key?(key) && @terms[key]&.last != target
            @terms[key] = nil
          elsif !@terms.key?(key) || base(source) == "ko"
            # Korean wins a shared spelling so its postpositions are always accepted.
            @terms[key] = [ source, target ]
          end
        end
      end

      def base(tag) = tag[/\A[^-]+/]
    end
  end
end
