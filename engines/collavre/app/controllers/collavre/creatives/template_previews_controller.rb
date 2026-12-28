# frozen_string_literal: true

module Collavre
  module Creatives
    # The rendered page behind the viewer of a Template Creative.
    class TemplatePreviewsController < Collavre::ApplicationController
      helper Collavre::PublicCreativesHelper
      allow_unauthenticated_access
      before_action :resume_session
      before_action :enforce_creatives_login_policy
      around_action :use_requested_locale

      def show
        template = Creative.find(params[:creative_id]).effective_origin
        return head :forbidden unless template.has_permission?(Current.user, :read)
        return head :not_found unless template.creative_type == "template"

        response.headers["Cache-Control"] = "private, no-store"
        @preview = PublicDocs::Preview.new(template, view_context, user: Current.user, page_id: params[:page])
        render layout: false
      end

      private

      # The page's language switch wins over the viewer's own setting here.
      def use_requested_locale(&action)
        I18n.with_locale(params[:locale].presence_in(PublicDocs::Languages::CODES) || I18n.locale, &action)
      end

      def enforce_creatives_login_policy
        require_authentication if SystemSetting.creatives_login_required?
      end
    end
  end
end
