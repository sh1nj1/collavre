# frozen_string_literal: true

module Collavre
  module PublicDocs
    # What a Template Creative's description selects: the standard view, the
    # built-in Docs layout, or its own Liquid code block.
    module TemplateSource
      BUILT_IN = %w[docs].freeze

      module_function

      # The Liquid to render, or nil. The block decides whether the reader may
      # see custom code.
      def read(template)
        # A preset is a starting point. Never expose a private copy's edits.
        code = fragment(template).at_css("pre code, pre")
        return code.text if code && yield

        built_in(name(template))
      end

      def built_in(key)
        return unless BUILT_IN.include?(key)

        Collavre::Engine.root.join("app/views/collavre/creatives/#{key}.liquid").read
      end

      def default?(template)
        name(template) == "default"
      end

      # What to call the template in a menu: the text around its code block.
      def label(template)
        HtmlText.truncated_label(title_html(template), 40)
      end

      def title_html(template)
        content = fragment(template)
        content.css("pre").remove
        return content.to_html if content.text.present?

        ERB::Util.html_escape(I18n.t("collavre.public_docs.preview.unnamed")).to_s
      end

      def name(template)
        # Older templates select their layout by name alone.
        template.data&.dig("template_preset").presence || fragment(template).text.strip.downcase
      end

      def fragment(template)
        Nokogiri::HTML5.fragment(template.description.to_s)
      end
    end
  end
end
