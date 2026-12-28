# frozen_string_literal: true

module Collavre
  module PublicDocs
    # Shows people who can read a Template Creative what it produces, laid out
    # with the template's own sample guide.
    class Preview
      attr_reader :document, :message

      def initialize(template, view, page_id: nil)
        @template, @view, @page_id = template, view, page_id
        render
      end

      private

      def render
        source = TemplateSource.read(@template) { true }
        return @message = missing_source_message if source.blank?

        sample = Sample.new(SampleData.for(@template), method(:link), @view)
        @document = Renderer.render_source(source, sample.assigns(@page_id), @view)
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

      def link(id)
        @view.creative_template_preview_path(@template, page: id, locale: @view.params[:locale].presence)
      end
    end
  end
end
