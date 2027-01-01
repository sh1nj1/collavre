# frozen_string_literal: true

module Collavre
  # /p/:public_id/:slug — the stable, indexable address of a publicly shared
  # creative, for search engines and shared links.
  #
  # A Template context opts into server rendering. Otherwise the body is the view a reader
  # already gets at /creatives?id=, so there is a single renderer for creative
  # content. The server adds only what crawlers and link unfurlers read before
  # any JavaScript runs: title, description, canonical and Open Graph tags (see
  # creatives/_public_meta). Signed-in visitors are sent to the app view.
  #
  # public_id only locates the creative; access is re-checked on every request,
  # so revoking the public share turns the address into a 404.
  module PublicCreativePage
    extend ActiveSupport::Concern

    included do
      helper Collavre::PublicCreativesHelper
    end

    def public_page
      creative = Creative.find_by!(public_id: params[:public_id])
      raise ActiveRecord::RecordNotFound unless public_page_visible?(creative)

      slug = creative.public_slug
      if params[:slug].to_s != slug
        redirect_to public_creative_path(public_id: creative.public_id, slug: slug.presence,
          linked_page: params[:linked_page].presence, **public_page_language), status: :moved_permanently
      elsif params[:linked_page].present?
        render_linked_page(creative)
      elsif Current.user
        redirect_to creatives_path(id: creative.id, lang: params[:lang].presence)
      else
        render_public_page(creative)
      end
    end

    # Always searches as a signed-out reader.
    def public_page_search
      root = Creative.find_by!(public_id: params[:public_id])
      raise ActiveRecord::RecordNotFound unless PublicDocs::Site.public_path?([ root ])

      response.headers["Cache-Control"] = "private, no-store"
      render json: { results: PublicDocs::Search.new(root, view_context).call(params[:q]) }
    end

    private

    def public_page_language
      { lang: params[:lang].presence, locale: params[:locale].presence }
    end

    def public_page_visible?(creative)
      creative.origin_id.nil? && creative.publicly_readable? && creative.has_permission?(Current.user, :read)
    end

    def render_public_page(creative)
      site = PublicDocs::Site.resolve(creative)

      @document = PublicDocs::Renderer.render(site, view_context) if site
      return render_document(site, creative) if @document

      # The index template and its client-side tree fetch are keyed on params[:id].
      params[:id] = creative.id.to_s
      @public_creative = creative
      @parent_creative = creative
      @creatives = []
      @shared_list = creative.all_shared_users
      render :index
    end

    def render_linked_page(creative)
      site = PublicDocs::Site.resolve(creative)
      raise ActiveRecord::RecordNotFound unless site&.root == creative

      link = PublicDocs::Site.children(creative.id, nil).where.not(origin_id: nil).find(params[:linked_page].to_s)
      if Current.user
        return redirect_to creative_template_view_path(creative, template: site.template.id, page: link.id, **public_page_language)
      end

      linked_site = PublicDocs::Site.new(creative, link, site.template)
      @document = PublicDocs::Renderer.render(linked_site, view_context)
      raise ActiveRecord::RecordNotFound unless @document

      @public_creative = link.origin
      @public_creative.ensure_public_id!
      render :document, layout: false
    end

    def render_document(site, creative)
      if site.page != creative
        return redirect_to public_creative_path(public_id: site.page.ensure_public_id!, slug: site.page.public_slug.presence,
          **public_page_language, anchor: "c-#{creative.id}")
      end

      @public_creative = creative
      render :document, layout: false
    end
  end
end
