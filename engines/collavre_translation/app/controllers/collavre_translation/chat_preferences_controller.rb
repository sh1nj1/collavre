module CollavreTranslation
  class ChatPreferencesController < Collavre::ApplicationController
    include Collavre::Comments::CommentScoping
    before_action :set_creative

    def show
      response.headers["Cache-Control"] = "no-store"
      render json: ChatPreference.settings(Current.user, @creative)
    end

    def update
      key = { user_id: Current.user.id, creative_id: @creative.id }
      case params[:mode]
      when "inherit"
        ChatPreference.where(key).delete_all
      when "on", "off"
        ChatPreference.upsert(key.merge(enabled: params[:mode] == "on"), unique_by: key.keys)
      else
        return head :unprocessable_entity
      end
      show
    end
  end
end
