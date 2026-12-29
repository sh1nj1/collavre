# frozen_string_literal: true

module Collavre
  module PublicDocs
    # The guide a template is previewed with, written by the template's author
    # and stored in data["template_sample"]:
    #
    #   { "title" => "...", "pages" => [ { "title" => "...", "body" => "Markdown" } ] }
    #
    # or one such guide per language, keyed by language code.
    module SampleData
      KEY = "template_sample"
      MAX_PAGES = 20
      MAX_TITLE = 200
      MAX_BYTES = 64.kilobytes

      module_function

      # The sample to show in the current language.
      def for(template)
        stored = template.data[KEY]
        return built_in unless valid?(stored)

        localized?(stored) ? stored[I18n.locale.to_s] || stored.values.first : stored
      end

      def built_in
        I18n.t("collavre.public_docs.preview.sample").deep_stringify_keys
      end

      def valid?(data)
        return false unless data.is_a?(Hash) && data.to_json.bytesize <= MAX_BYTES

        localized?(data) ? data.values.all? { |guide| guide?(guide) } : guide?(data)
      end

      def localized?(data)
        data.any? && (data.keys - Languages::CODES).empty?
      end

      def guide?(data)
        fields?(data, "title", "pages") && title?(data["title"]) && data["pages"].is_a?(Array) &&
          data["pages"].size.between?(1, MAX_PAGES) && data["pages"].all? { |page| page?(page) }
      end

      # Converting an inline image stores a file, which a preview must not do.
      def page?(data)
        fields?(data, "title", "body") && title?(data["title"]) && data["body"].is_a?(String) &&
          !data["body"].match?(/data:image/i)
      end

      def fields?(data, *names)
        data.is_a?(Hash) && data.keys.sort == names.sort
      end

      def title?(value)
        value.is_a?(String) && value.present? && value.length <= MAX_TITLE
      end
    end
  end
end
