# frozen_string_literal: true

module Collavre
  module PublicDocs
    # Shows people who can read a Template Creative what it produces: a public
    # guide that uses it, as an anonymous reader sees it, or else a sample.
    class Preview
      GUIDE_CANDIDATES = 20

      attr_reader :document, :page_urls, :message

      def initialize(template, view, user:, page_id: nil)
        @template, @view, @user, @page_id = template, view, user, page_id
        render
      end

      private

      def render
        source = TemplateSource.read(@template) { true }
        return @message = missing_source_message if source.blank?

        @document, @page_urls = Renderer.render_source(source, guide_assigns || sample_assigns, @view)
        @message = text(:empty) unless @document
      rescue Liquid::Error => error
        @message = text(:invalid, error: error.message)
      end

      def missing_source_message
        text(TemplateSource.default?(@template) ? :default : :missing)
      end

      def text(key, **options)
        I18n.t("collavre.public_docs.preview.#{key}", **options)
      end

      def guide_assigns
        root = guide
        Page.new(Site.new(root, page_of(root), @template), @view, link: ->(row) { link(row.id) }).assigns if root
      rescue Page::TooLarge
        nil
      end

      def sample_assigns
        Sample.assigns(@page_id, method(:link))
      end

      def link(id)
        @view.creative_template_preview_path(@template, page: id)
      end

      # Limited to the guides of the template's owner and the viewer.
      # Site.resolve keeps guides that are not public, or that disable the
      # template, out of the preview.
      def guide
        Creative.active.where(origin_id: nil, user_id: [ @template.user_id, @user&.id ].compact)
          .where("data ->> 'context_ids' LIKE ?", "%#{@template.id}%").order(:id)
          .lazy.select { |row| row.context_ids.include?(@template.id) }.first(GUIDE_CANDIDATES)
          .find { |row| uses_template?(row) }
      end

      def uses_template?(row)
        site = Site.resolve(row)
        site && site.root == row && site.template == @template
      end

      # An article shows more of a layout than the directory, so it opens first.
      def page_of(root)
        return root if @page_id.to_s == root.id.to_s

        rows = Creative.active.where(parent_id: root.id, origin_id: nil).order(:sequence, :id)
        pages = Creatives::PermissionResolver.new(nil).visible(rows)
        pages.find_by(id: @page_id) || pages.first || root
      end
    end
  end
end
