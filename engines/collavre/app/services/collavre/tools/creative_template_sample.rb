# frozen_string_literal: true

module Collavre
  module Tools
    # The template_sample input shared by creative_create_service and
    # creative_update_service: the guide a template is previewed with.
    module CreativeTemplateSample
      TEMPLATE_TYPE = "template"

      SAMPLE_PARAM_DESCRIPTION = "Sample guide shown in the preview of a Creative of type 'template' (the layout of " \
        "public guide pages). Always write one when you create a template, and update it when you change the layout, " \
        "so the preview shows what the design is for: use headings, lists, tables and code where the layout styles them. " \
        "Replaces the whole sample. Shape: {title: 'Guide title', pages: [{title: 'Page title', body: 'Markdown'}]} " \
        "with 1-#{PublicDocs::SampleData::MAX_PAGES} pages, or one such guide per language: {en: {...}, ko: {...}}. " \
        "Headings in body become the page outline. IDs, links and navigation are generated. " \
        "At most #{PublicDocs::SampleData::MAX_BYTES / 1024} KB; no data: images. Everyone who can read the template sees " \
        "it, so use made-up content, never private data. The template's own description is a name line followed by " \
        "one ```liquid code block, or just 'Docs' or 'Reading' for a built-in layout; it is stored whole."

      private

      # The type the Creative will have once the call is applied.
      def template_type?(creative_type, current = nil)
        return current == TEMPLATE_TYPE if creative_type.nil?

        creative_type.valid_encoding? && Creatives::TypeTransition.normalize(creative_type) == TEMPLATE_TYPE
      end

      def template_sample_error(sample, creative_type, current = nil)
        return if sample.nil?
        return { error: type_error_message(:template_type_required) } unless template_type?(creative_type, current)

        { error: type_error_message(:invalid_template_sample) } unless PublicDocs::SampleData.valid?(sample.deep_stringify_keys)
      end

      def assign_template_sample(creative, sample)
        return false if sample.nil?

        creative.data = (creative.data || {}).merge(PublicDocs::SampleData::KEY => sample.deep_stringify_keys)
        true
      end
    end
  end
end
