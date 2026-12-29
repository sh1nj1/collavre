# frozen_string_literal: true

module Collavre
  module PublicDocs
    # Collavre search within one guide, by default as a signed-out reader. Results
    # name the page and block that show the match, so only rows the pages
    # render count: no archived or denied branches.
    class Search
      LIMIT = 20
      MAX_QUERY = 100
      EXCERPT_RADIUS = 50

      def initialize(root, view, user: nil)
        @root, @view, @user = root, view, user
        @locale = Languages.target(view)
      end

      def call(query)
        @query = query.to_s.squish.first(MAX_QUERY)
        return [] if @query.empty?

        @locations = locations
        hits = locate(matches.first(LIMIT))
        @texts, = Translations.translate(hits.flatten.map(&:effective_origin).uniq, @locale, request: false)
        hits.map { |row, page| result(row, page) }
      end

      private

      # Matches in the language being read come before those in the original.
      def matches
        scope = Creative.where(id: @locations.keys)
        found = Creatives::IndexQuery.new(user: @user, scope: scope,
          params: { id: @root.id, search: @query, simple: true }).call.creatives.map(&:id)
        Translations.search(scope, @query, @locale) | found
      end

      # Index searchable source IDs by their first visible [block, page].
      # Following only visible parents excludes entire hidden branches before
      # ranking. A repeated source cannot start another traversal.
      def locations
        found = {}
        parents = [ @root.id ]
        Page::MAX_DEPTH.times do
          rows = Site.children(parents, @user).pluck(:id, :origin_id, :parent_id)
          parents = rows.filter_map do |id, origin, parent|
            source = origin || id
            next if source == @root.id || found.key?(source)

            found[source] = [ id, parent == @root.id ? id : found.fetch(parent).last ]
            source
          end
          break if parents.empty?
        end
        found
      end

      def locate(ids)
        pairs = @locations.values_at(*ids)
        rows = Creative.where(id: pairs.flatten.uniq).preload(:origin).index_by(&:id)
        pairs.map { |pair| rows.values_at(*pair) }
      end

      def result(row, page)
        { page: page.id, section: (row.id unless row == page), title: @view.public_html_title(html(page)),
          text: excerpt(html(row)) || @view.public_html_title(html(row)) }
      end

      def html(row)
        source = row.effective_origin
        @texts.fetch(source.id, source.description)
      end

      # The text around the first word found. A match by meaning has none.
      def excerpt(html)
        text = @view.public_html_text(html)
        word = @query.split.find { |candidate| text.downcase.include?(candidate.downcase) }
        @view.excerpt(text, word, radius: EXCERPT_RADIUS) if word
      end
    end
  end
end
