# frozen_string_literal: true

module Collavre
  module Creatives
    # A Creative laid out by one of its context templates, for whoever can read
    # it: "View with … template" in the Creative menu.
    class TemplateViewsController < DocumentsController
      def show
        reader = PublicDocs::Reader.new(@creative, Current.user)
        choice = reader.choice(params[:template])
        @site = reader.site(choice, page_id: params[:page].presence) if choice
        return head :not_found unless @site
        return redirect_to(guide_address) unless @site.root.id == params[:creative_id].to_i

        render_guide(choice.source)
        @title = @document&.title || t("collavre.public_docs.preview.title")
        render layout: false
      end

      def search
        render json: { results: PublicDocs::Search.new(@creative, view_context, user: Current.user).call(params[:q]) }
      end

      private

      # Pages are addressed below their guide, like the public ones.
      def guide_address
        inside = params[:page].blank? && [ @site.root, @site.page ].exclude?(@creative)
        address(@site.page, anchor: ("c-#{@creative.id}" if inside))
      end

      def address(row, **options)
        creative_template_view_path(@site.root, template: @site.template.id, page: (row.id unless row == @site.root),
          locale: params[:locale].presence, **options)
      end

      def render_guide(source)
        view = view_context
        search_url = search_creative_template_view_path(@site.root, locale: params[:locale].presence)
        page = PublicDocs::Page.new(@site, view, link: method(:address), search_url: search_url)
        @document = PublicDocs::Renderer.render_page(source, page, view)
        @message = message(:empty) unless @document
      rescue Liquid::Error => error
        @message = message(:invalid, error: error.message)
      rescue PublicDocs::Page::TooLarge
        @message = message(:too_large)
      end

      def message(key, **options)
        t("collavre.public_docs.preview.#{key}", **options)
      end
    end
  end
end
