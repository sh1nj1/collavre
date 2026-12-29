module CollavreTranslation
  class CreativeTranslationsController < Collavre::ApplicationController
    include TranslationLocale
    allow_unauthenticated_access
    before_action :require_authentication, if: -> { Collavre::SystemSetting.creatives_login_required? }
    before_action :load_creative

    def show
      render_translation(Translation.for_creative(@creative, target_locale))
    end

    def create
      render_translation(Translation.request!(@creative.effective_origin, target_locale))
    end

    private

    def load_creative
      @creative = Collavre::Creative.find(params[:creative_id])
      return head(Current.user ? :forbidden : :unauthorized) unless @creative.has_permission?(Current.user, :read)
      return head :forbidden unless @creative.effective_origin.has_permission?(Current.user, :read)

      return head :service_unavailable unless CollavreTranslation.enabled?
      unless translation_allowed?
        return head :no_content if request.get? && params[:auto] == "1"

        return head :forbidden
      end

      head :unprocessable_entity unless Translation::SUPPORTED_LOCALES.include?(target_locale)
    end

    def translation_allowed?
      manual_request? || ContentTranslationPolicy.enabled?(
        @creative.effective_origin, Current.user, automatic: params[:auto] == "1"
      )
    end

    # Readers who turned automatic translation off can still ask for one explicitly.
    def manual_request?
      Current.user.present? && params[:manual] == "1"
    end

    def render_translation(record)
      response.headers["Cache-Control"] = "no-store"
      render json: { status: record&.status || "missing", content: record&.content,
        source_digest: Translation.source_identity(Translation.source(@creative)),
        original_html: original_html }
    end

    # Workspace tree labels are built from the stored description, so they need
    # the source before YouTube anchors (and their text) become empty iframes.
    def original_html
      return @creative.title_html if params[:embed] == "0"

      helpers.embed_youtube_iframe(Translation.source(@creative))
    end
  end
end
