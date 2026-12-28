# frozen_string_literal: true

module Collavre
  module Creatives
    # The rendered page behind the viewer of a Template Creative.
    class TemplatePreviewsController < DocumentsController
      def show
        return head :not_found unless @creative.creative_type == "template"

        preview = PublicDocs::Preview.new(@creative, view_context, user: Current.user, page_id: params[:page])
        @document, @message = preview.document, preview.message
        @title = t("collavre.public_docs.preview.title")
        @body_data = { preview: true }
        render layout: false
      end
    end
  end
end
