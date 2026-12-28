# frozen_string_literal: true

module Collavre
  module PublicDocs
    # Collavre search within one public guide, as a signed-out reader. Results
    # name the page and block that show the match, so only rows the pages
    # render count: no archived, denied or linked branches.
    class Search
      LIMIT = 20
      MAX_QUERY = 100
      EXCERPT_RADIUS = 50

      def initialize(root, view)
        @root, @view = root, view
        @locale = Languages.target(view)
      end

      def call(query)
        @query = query.to_s.squish.first(MAX_QUERY)
        return [] if @query.empty?

        hits = locate(matches).first(LIMIT)
        @texts, = Translations.translate(hits.flatten.uniq, @locale, request: false)
        hits.map { |row, page| result(row, page) }
      end

      private

      # Matches in the language being read come before those in the original.
      def matches
        scope = Creative.active.where(origin_id: nil).where(id: CreativeHierarchy.where(ancestor_id: @root.id)
          .where("generations > 0").select(:descendant_id))
        found = Creatives::IndexQuery.new(user: nil, scope: scope,
          params: { id: @root.id, search: @query, simple: true }).call.creatives.map(&:id)
        Translations.search(visible(scope), @query, @locale) | found
      end

      # [ row, page ] for every id whose whole path below the root is visible.
      def locate(ids)
        paths = CreativeHierarchy.where(descendant_id: ids).order(:generations)
          .pluck(:descendant_id, :ancestor_id).group_by(&:first)
          .transform_values { |pairs| pairs.map(&:last).take_while { |id| id != @root.id } }
        rows = visible(Creative.active.where(origin_id: nil, id: paths.values.flatten.uniq)).index_by(&:id)
        ids.filter_map do |id|
          path = rows.values_at(*paths[id])
          [ path.first, path.last ] if path.all?
        end
      end

      def visible(scope)
        Creatives::PermissionResolver.new(nil).visible(scope)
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
