# frozen_string_literal: true

module Collavre
  module PublicDocs
    class Renderer
      TAGS = %w[header footer nav aside article main section details summary div span a p br hr
                h1 h2 h3 h4 h5 h6 strong em b i u s del small ol ul li blockquote pre code img
                table thead tbody tr th td figure figcaption kbd mark sub sup].freeze
      ATTRIBUTES = %w[class id href src alt title aria-label aria-current open data-action data-id].freeze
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
        return if source.blank? || source.bytesize > 64.kilobytes

        assigns = Page.new(site, view).assigns
        return unless assigns

        template = Liquid::Template.parse(source, environment: ENVIRONMENT)
        html = template.render!(assigns, strict_variables: true, strict_filters: true)
        content = view.sanitize(html, tags: TAGS, attributes: ATTRIBUTES).presence
        return unless content

        [ content, assigns["pages"].to_h { |row| [ row["id"], row["url"] ] } ]
      rescue Liquid::Error, Page::TooLarge => error
        Rails.logger.warn("Public template #{site.template.id} skipped: #{error.class}")
        nil
      end
    end
  end
end
