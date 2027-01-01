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

      # Page expands each source once per article, but every placement
      # (including repeated links) consumes a row before deduplication.
      class Article
        attr_reader :parents, :sections, :page

        def initialize(id, source, root, remaining)
          @remaining = remaining
          @parents = [ source ]
          @seen = Set[root, source]
          @page = id
          @sections = {}
        end

        def expand(groups)
          rows = @parents.flat_map { |parent| groups.fetch(parent, []) }
          @remaining -= rows.size
          return false if @remaining.negative?

          @parents = rows.filter_map do |id, origin, _|
            source = origin || id
            next unless @seen.add?(source)

            @sections[source] = [ id, @page ]
            source
          end
          true
        end
      end

      def locations
        pages = Site.children(@root.id, @user).limit(Page::MAX_ROWS + 1).pluck(:id, :origin_id)
        remaining = Page::MAX_ROWS - pages.size
        return {} if remaining.negative?

        articles = {}
        pages.each do |id, origin|
          source = origin || id
          articles[source] ||= Article.new(id, source, @root.id, remaining) unless source == @root.id
        end
        expand_articles(articles)
        # Prefer a direct page over a section linking to the same source.
        found = articles.transform_values { |article| [ article.page, article.page ] }
        articles.each_value do |article|
          article.sections.each { |source, pair| found[source] ||= pair }
        end
        found
      end

      # Batch one query per depth, even when articles share sources.
      def expand_articles(articles)
        Page::MAX_DEPTH.times do
          parents = articles.values.flat_map(&:parents).uniq
          break if parents.empty?

          groups = Site.children(parents, @user).pluck(:id, :origin_id, :parent_id).group_by(&:last)
          articles.select! { |_, article| article.expand(groups) }
        end
        articles.select! { |_, article| article.parents.empty? }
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
