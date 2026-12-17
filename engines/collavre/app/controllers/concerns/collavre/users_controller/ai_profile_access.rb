module Collavre
  module UsersController::AiProfileAccess
    extend ActiveSupport::Concern

    private

    def ai_profile_editable?
      Current.user.system_admin? || @user.created_by_id == Current.user.id
    end

    def verify_ai_profile_access
      return if ai_profile_editable? || @user.searchable? || shared_ai_profile?

      return if Current.user.contact_users.where(id: @user.id).exists?

      head :not_found
    end

    def shared_ai_profile?
      resolver = Creatives::PermissionResolver.new(@user)
      scope = Creative.where("#{resolver.rank_sql(public_access: false)} >= ?", CreativeShare.permissions[:feedback])
      Creatives::PermissionResolver.new(Current.user).visible(scope).exists?
    end
  end
end
