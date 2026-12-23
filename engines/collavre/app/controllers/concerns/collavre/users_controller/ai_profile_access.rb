module Collavre
  module UsersController::AiProfileAccess
    extend ActiveSupport::Concern

    private

    def ai_profile_editable?
      @user.ai_profile_editable_by?(Current.user)
    end

    def verify_ai_profile_access
      return if ai_profile_editable? || @user.searchable? || shared_ai_profile?

      return if Current.user.contact_users.where(id: @user.id).exists?

      head :not_found
    end

    def shared_ai_profile?
      scope = Creatives::PermissionResolver.new(@user).granted(Creative.all, minimum: :feedback, public_access: false)
      Creatives::PermissionResolver.new(Current.user).visible(scope).exists?
    end
  end
end
