# frozen_string_literal: true

module Collavre
  module PublicDocs
    # What a Template Creative's description selects: the standard view, the
    # built-in Docs layout, or its own Liquid code block.
    module TemplateSource
      module_function

      # The Liquid to render, or nil. The block decides whether the reader may
      # see custom code.
      def read(template)
        case name(template)
        when "default" then nil
        when "docs" then Collavre::Engine.root.join("app/views/collavre/creatives/docs.liquid").read
        else fragment(template).at_css("pre code, pre")&.text if yield
        end
      end

      def default?(template)
        name(template) == "default"
      end

      def name(template)
        fragment(template).text.strip.downcase
      end

      def fragment(template)
        Nokogiri::HTML5.fragment(template.description.to_s)
      end
    end
  end
end
