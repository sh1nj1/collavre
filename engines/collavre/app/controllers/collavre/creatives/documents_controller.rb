# frozen_string_literal: true

module Collavre
  module Creatives
    # Shared by the pages that render a Creative through a template in the app.
    class DocumentsController < Collavre::ApplicationController
      helper Collavre::PublicCreativesHelper
      allow_unauthenticated_access
      before_action :resume_session
      before_action :enforce_creatives_login_policy
      before_action :set_creative
      around_action :use_requested_locale

      private

      def set_creative
        response.headers["Cache-Control"] = "private, no-store"
        @creative = Creative.find(params[:creative_id]).effective_origin
        head :forbidden unless @creative.has_permission?(Current.user, :read)
      end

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
