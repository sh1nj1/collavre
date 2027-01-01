# frozen_string_literal: true

module Collavre
  module PublicDocs
    class Page
      class TooLarge < StandardError; end

      MAX_ROWS = 1500
      MAX_DEPTH = 32
      BLOCKS = "p, div, h1, h2, h3, h4, h5, h6"
      # Content a plain-text label drops.
      RICH = "a, img, pre, code, table, ul, ol, blockquote, figure, details, br, hr, input, video"

      # Everything a template can read. +pages+ exclude the root, whose own
      # sections are the page links.
      def self.compose(root, pages, index, sections, content)
        all = [ root, *pages ]
        sections = pages if index.zero?
        {
          "root" => root, "pages" => pages, "current" => all[index].merge(content),
          "previous" => index.positive? ? all[index - 1] : nil, "next" => all[index + 1],
          "sections" => sections, "toc" => sections.select { |row| row["has_children"] },
          "labels" => I18n.t("collavre.public_docs").except(:preview).stringify_keys
        }
      end

      # Whether showing only the label would lose text, structure or media.
      def self.rich?(html)
        fragment = Nokogiri::HTML5.fragment(html.to_s)
        fragment.text.squish.length > PublicCreativesHelper::PUBLIC_TITLE_MAX_LENGTH ||
          fragment.at_css(RICH).present? ||
          fragment.css(BLOCKS).count { |node| node.text.present? && node.at_css(BLOCKS).nil? } > 1
      end

      # +link+ and +search_url+ override the public addresses, e.g. to stay
      # inside a template view.
      def initialize(site, view, link: nil, search_url: nil)
        @site, @view = site, view
        @link = link || method(:public_url)
        @search_url = search_url
        @remaining = MAX_ROWS
        @children = {}
        @texts = {}
        @locale = Languages.target(view)
        @translating = 0
      end

      # Blocks of the composed page whose translation is not ready yet.
      attr_reader :translating

      def search_url
        @search_url || @view.public_creative_search_path(public_id: @site.root.ensure_public_id!, **language_params)
      end

      def assigns
        localize([ @site.root ])
        root = page_link(@site.root)
        pages = navigation
        index = [ root, *pages ].index { |item| item["id"] == @site.page.id }
        return unless index

        self.class.compose(root, pages, index, index.zero? ? [] : outline, content(@site.page))
      end

      private

      def navigation
        rows = children([ @site.root ])
        branches = Creatives::ChildrenIndex.new(user: @site.user, show_archived: false)
        branches.index_presence(rows)
        rows.map { |row| page_link(row).merge("has_children" => branches.has_children?(row)) }
      end

      def children(parents)
        placements = parents.to_h { |row| [ row.origin_id || row.id, row.id ] }
        rows = Site.children(placements.keys, @site.user).preload(:origin).limit(@remaining + 1).to_a
        @remaining -= rows.size
        raise TooLarge if @remaining.negative?

        localize(rows)
        @children.merge!(rows.group_by { |row| placements.fetch(row.parent_id) })
        rows
      end

      # A signed-in reader may be looking at private text, so only translations
      # that exist already are shown to them.
      def localize(rows)
        texts, waiting = Translations.translate(rows.map(&:effective_origin).uniq, @locale, request: @site.user.nil?)
        @texts.merge!(texts)
        @translating += waiting
      end

      def html(row)
        source = row.effective_origin
        @texts.fetch(source.id, source.description)
      end

      def outline
        # Expand each source once to bound cycles and keep section IDs unique.
        seen = Set[@site.root.id]
        # The navigation rows cached for the root would lead back to this page.
        @children.delete(@site.root.id)
        level = [ @site.page ]
        MAX_DEPTH.times do
          parents = level.select { |row| seen.add?(row.origin_id || row.id) }
          level = parents.empty? ? [] : children(parents)
          return flatten(@site.page, 2) if level.empty?
        end
        raise TooLarge
      end

      def flatten(parent, level)
        @children.fetch(parent.id, []).flat_map do |row|
          item = summary(row, level).merge("has_children" => @children.key?(row.id),
            "url" => "#c-#{row.id}", **content(row))
          [ item, *flatten(row, level + 1) ]
        end
      end

      def summary(row, level)
        { "id" => row.id, "label" => @view.public_html_title(html(row)), "level" => level }
      end

      def content(row)
        { "description" => html(row), "rich" => self.class.rich?(html(row)) }
      end

      def page_link(row)
        summary(row, row == @site.root ? 0 : 1).merge("url" => @link.call(row), "has_children" => true)
      end

      def public_url(row)
        target = row.origin_id ? @site.root : row
        @view.public_creative_path(public_id: target.ensure_public_id!, slug: target.public_slug.presence,
          linked_page: (row.id if row.origin_id), **language_params)
      end

      def language_params
        { lang: @view.params[:lang].presence, locale: @view.params[:locale].presence }
      end
    end
  end
end
