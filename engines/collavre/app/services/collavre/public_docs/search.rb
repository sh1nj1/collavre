# frozen_string_literal: true

module Collavre
  module PublicDocs
    # Collavre search within one guide, by default as a signed-out reader. Results
    # name the page and block that show the match, so only rows the pages
    # render count: no archived, denied or linked branches.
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

        hits = locate(matches.first(LIMIT))
        @texts, = Translations.translate(hits.flatten.uniq, @locale, request: false)
        hits.map { |row, page| result(row, page) }
      end

      private

      # Matches in the language being read come before those in the original.
      def matches
        scope = Creative.where(id: rendered_ids)
        found = Creatives::IndexQuery.new(user: @user, scope: scope,
          params: { id: @root.id, search: @query, simple: true }).call.creatives.map(&:id)
        Translations.search(scope, @query, @locale) | found
      end

      # Hidden branches go before the search, whose result limit they would
      # otherwise use up.
      def rendered_ids
        below = CreativeHierarchy.where(ancestor_id: @root.id).where("generations > 0").pluck(:descendant_id)
        shown = visible(Creative.active.where(origin_id: nil, id: below)).pluck(:id)
        shown - CreativeHierarchy.where(ancestor_id: below - shown).pluck(:descendant_id)
      end

      # [ row, page ] for every id, best match first.
      def locate(ids)
        paths = CreativeHierarchy.where(descendant_id: ids).order(:generations)
          .pluck(:descendant_id, :ancestor_id).group_by(&:first)
          .transform_values { |pairs| pairs.map(&:last).take_while { |id| id != @root.id } }
        rows = Creative.where(id: paths.values.flatten.uniq).index_by(&:id)
        ids.map { |id| rows.values_at(id, paths[id].last) }
      end

      def visible(scope)
        Creatives::PermissionResolver.new(@user).visible(scope)
      end

      def result(row, page)
        { page: page.id, section: (row.id unless row == page), title: @view.public_html_title(html(page)),
          text: excerpt(html(row)) || @view.public_html_title(html(row)) }
      end

      def html(row)
        @texts.fetch(row.id, row.description)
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
