# frozen_string_literal: true

module Collavre
  # robots.txt and sitemap.xml for the public creative pages.
  #
  # List explicitly published creatives at any depth. Inherited access
  # alone does not give a descendant its own sitemap entry.
  # When login is required, robots blocks crawling and the sitemap is empty.
  class SeoController < ApplicationController
    allow_unauthenticated_access

    SITEMAP_PAGE_SIZE = 10_000
    CACHE_TTL = 1.hour

    def self.sitemap_page_size
      SITEMAP_PAGE_SIZE
    end

    def robots
      expires_in CACHE_TTL, public: true
      render plain: robots_body, content_type: "text/plain"
    end

    def sitemap
      expires_in CACHE_TTL, public: true
      @creatives = []
      return render(formats: :xml) if SystemSetting.creatives_login_required?

      return render(formats: :xml) unless params[:page].nil? || params[:page].is_a?(String)

      candidates = published_creatives
      page_size = self.class.sitemap_page_size
      page_count = (candidates.count + page_size - 1) / page_size
      if params[:page].blank? && page_count > 1
        @page_count = page_count
        return render(:sitemap_index, formats: :xml)
      end

      page = [ params[:page].to_i, 1 ].max
      return render(formats: :xml) if page > page_count

      @creatives = candidates.order(:id).limit(page_size).offset((page - 1) * page_size)
      render formats: :xml
    end

    private

    # Read direct grants so publishing and revoking take effect even while
    # the background job is rebuilding the permission cache. A template is a
    # layout, not a page to read.
    def published_creatives
      shared_ids = CreativeShare.where(user_id: nil).where.not(permission: :no_access).select(:creative_id)
      Creative.active.where(id: shared_ids, origin_id: nil).where.not(public_id: nil)
        .where("COALESCE(data ->> 'kind', '') <> 'template'")
    end

    def robots_body
      return "User-agent: *\nDisallow: /\n" if SystemSetting.creatives_login_required?

      prefix = request.script_name
      # A /p/ page is client-rendered, so crawlers also need its assets, the
      # tree JSON it loads and the attachments in its body. The JSON endpoints
      # only ever return public content to an anonymous request, and attachment
      # endpoints authorize every request (Collavre::BlobAccess), so a crawler
      # only ever receives attachments of public content.
      <<~ROBOTS
        User-agent: *
        Allow: #{prefix}/p/
        Allow: #{Rails.application.config.assets.prefix}/
        Allow: #{ActiveStorage.routes_prefix}/
        Allow: #{prefix}/public-assets/
        Allow: #{prefix}/creatives?format=json
        Allow: #{prefix}/creatives/*/children
        Disallow: /
        Allow: #{prefix}/sitemap.xml

        Sitemap: #{sitemap_url}
      ROBOTS
    end
  end
end
