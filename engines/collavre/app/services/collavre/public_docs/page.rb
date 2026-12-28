# frozen_string_literal: true

module Collavre
  module PublicDocs
    class Page
      class TooLarge < StandardError; end

      MAX_ROWS = 1500
      MAX_DEPTH = 32

      def initialize(site, view)
        @site, @view = site, view
        @remaining = MAX_ROWS
        @children = {}
      end

      def assigns
        root = page_link(@site.root)
        pages = navigation
        all = [ root, *pages ]
        index = all.index { |item| item["id"] == @site.page.id }
        return unless index

        sections = index.zero? ? pages : outline
        {
          "root" => root, "pages" => pages, "current" => all[index],
          "previous" => index.positive? ? all[index - 1] : nil, "next" => all[index + 1],
          "sections" => sections, "toc" => sections.select { |row| row["has_children"] },
          "labels" => I18n.t("collavre.public_docs").stringify_keys
        }
      end

      private

      def navigation
        rows = children([ @site.root ])
        branches = Creatives::ChildrenIndex.new(user: nil, show_archived: false)
        branches.index_presence(rows)
        rows.map { |row| page_link(row).merge("has_children" => branches.has_children?(row)) }
      end

      def children(parents)
        scope = Creative.active.where(parent_id: parents.map(&:id), origin_id: nil).order(:sequence, :id)
        rows = Creatives::PermissionResolver.new(nil).visible(scope).limit(@remaining + 1).to_a
        @remaining -= rows.size
        raise TooLarge if @remaining.negative?

        @children.merge!(rows.group_by(&:parent_id))
        rows
      end

      def outline
        level = [ @site.page ]
        MAX_DEPTH.times do
          level = children(level)
          return flatten(@site.page, 2) if level.empty?
        end
        raise TooLarge
      end

      def flatten(parent, level)
        @children.fetch(parent.id, []).flat_map do |row|
          item = summary(row, level).merge("has_children" => @children.key?(row.id),
            "description" => row.description, "url" => "#c-#{row.id}")
          [ item, *flatten(row, level + 1) ]
        end
      end

      def summary(row, level)
        { "id" => row.id, "label" => @view.public_creative_title(row), "level" => level }
      end

      def page_link(row)
        url = @view.public_creative_path(public_id: row.ensure_public_id!, slug: row.public_slug.presence,
          lang: @view.params[:lang].presence, locale: @view.params[:locale].presence)
        summary(row, row == @site.root ? 0 : 1).merge("url" => url, "has_children" => true)
      end
    end
  end
end
