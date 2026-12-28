# frozen_string_literal: true

module Collavre
  module PublicDocs
    class Renderer
      TAGS = %w[header footer nav aside article main section details summary div span a p br hr
                h1 h2 h3 h4 h5 h6 strong em b i u s del small ol ul li blockquote pre code img
                table thead tbody tfoot tr th td figure figcaption kbd mark sub sup
                input video source].freeze
      ATTRIBUTES = %w[class id href src alt title aria-label aria-current open data-action data-id
                      type lang hreflang disabled checked colspan rowspan controls preload poster width height].freeze
      module Filters
        def escape(value)
          CGI.escapeHTML(value.to_s)
        end
      end

      ENVIRONMENT = Liquid::Environment.build(error_mode: :strict) do |env|
        env.strainer_template = Class.new(Liquid::StrainerTemplate)
        env.register_filter(Filters)
        env.tags.slice!("if", "unless", "for", "comment", "raw")
        env.default_resource_limits = { render_length_limit: 2.megabytes, render_score_limit: 50_000,
                                        assign_score_limit: 50_000 }
      end

      def self.render(site, view)
        source = site.source
        render_page(source, Page.new(site, view), view) if source.present?
      rescue Liquid::Error, Page::TooLarge => error
        Rails.logger.warn("Public template #{site.template.id} skipped: #{error.class}")
        nil
      end

      def self.render_page(source, page, view)
        assigns = page.assigns
        document = render_source(source, assigns, view) if assigns
        document&.tap { document.search_url, document.translating = page.search_url, page.translating }
      end

      # A sanitized Document, or nil without any output.
      def self.render_source(source, assigns, view)
        return if source.bytesize > 64.kilobytes

        template = Liquid::Template.parse(source, environment: ENVIRONMENT)
        html = template.render!(assigns.merge("languages" => Languages.links(view)), strict_variables: true, strict_filters: true)
        content = view.sanitize(strip_inputs(html), tags: TAGS, attributes: ATTRIBUTES).presence
        return unless content

        Document.new(html: content, title: assigns["current"]["label"], translating: 0,
          page_urls: assigns["pages"].to_h { |row| [ row["id"], row["url"] ] })
      end

      # Stored descriptions only carry disabled task-list checkboxes; hold
      # template markup to the same rule so it cannot collect input.
      def self.strip_inputs(html)
        fragment = Loofah.html5_fragment(html)
        fragment.css("input").each do |node|
          node.remove unless node["type"] == "checkbox" && node.has_attribute?("disabled")
        end
        fragment.to_html
      end
      private_class_method :strip_inputs
    end
  end
end
