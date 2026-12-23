module Collavre
  module UsersController::AdminOperations
    extend ActiveSupport::Concern

    USERS_PER_PAGE = 20

    included do
      before_action :require_system_admin!, only: [ :index, :grant_system_admin, :revoke_system_admin, :unlock, :lock ]
    end

    def index
      @withdrawals = WithdrawalRequest.includes(:user).order(:created_at)
      @filters = user_filters
      users = filtered_users
      @total_user_pages = [ (users.count.to_f / USERS_PER_PAGE).ceil, 1 ].max
      @user_page = [ [ params[:page].to_i, 1 ].max, @total_user_pages ].min
      @users = users
        .includes(:sessions, :devices, avatar_attachment: :blob)
        .order(created_at: :desc, id: :desc)
        .offset((@user_page - 1) * USERS_PER_PAGE)
        .limit(USERS_PER_PAGE)
    end

    def destroy
      @user = Collavre::User.find(params[:id])

      if @user == Current.user
        redirect_to users_index_redirect_path, alert: I18n.t("collavre.users.destroy.cannot_delete_self")
        return
      end

      allowed = Current.user.system_admin? ||
                (@user.ai_user? && @user.created_by_id == Current.user.id)

      unless allowed
        fallback = user_path(Current.user, tab: "contacts")
        redirect_back fallback_location: fallback, alert: I18n.t("collavre.users.destroy.not_authorized")
        return
      end

      if @user.withdrawal_request
        redirect_to users_index_redirect_path, alert: I18n.t("collavre.withdrawal.review_required")
        return
      end

      if @user.destroy
        redirect_after_user_destroy
      else
        redirect_to users_index_redirect_path, alert: I18n.t("collavre.users.destroy.failure")
      end
    end

    def grant_system_admin
      @user = Collavre::User.find(params[:id])

      if @user.update(system_admin: true)
        redirect_to users_index_redirect_path, notice: I18n.t("collavre.users.system_admin.granted")
      else
        redirect_to users_index_redirect_path, alert: I18n.t("collavre.users.system_admin.failed")
      end
    end

    def revoke_system_admin
      @user = Collavre::User.find(params[:id])

      if @user.update(system_admin: false)
        redirect_to users_index_redirect_path, notice: I18n.t("collavre.users.system_admin.revoked")
      else
        redirect_to users_index_redirect_path, alert: I18n.t("collavre.users.system_admin.failed")
      end
    end

    def unlock
      @user = Collavre::User.find(params[:id])
      @user.unlock_account!
      redirect_to users_index_redirect_path, notice: I18n.t("collavre.users.unlock.success", name: @user.display_name)
    end

    def lock
      @user = Collavre::User.find(params[:id])
      if @user == Current.user
        redirect_to users_index_redirect_path, alert: I18n.t("collavre.users.lock.cannot_lock_self")
        return
      end
      @user.lock_account!
      redirect_to users_index_redirect_path, notice: I18n.t("collavre.users.lock.success", name: @user.display_name)
    end

    private

    def redirect_after_user_destroy
      fallback = Current.user.system_admin? ? users_path : user_path(Current.user, tab: "contacts")
      return redirect_to users_index_redirect_path, notice: I18n.t("collavre.users.destroy.success") if Current.user.system_admin? && params[:page].present?

      redirect_back fallback_location: fallback, notice: I18n.t("collavre.users.destroy.success")
    end

    def user_filters
      params.permit(:q, :no_push, :notifications, :locked, :admin, :ai_agent).to_h.compact_blank
    end

    def filtered_users
      filters = user_filters
      users = Collavre::User.all
      users = users.where.missing(:devices) if filters[:no_push] == "1"
      users = users.where(notifications_enabled: true) if filters[:notifications] == "1"
      users = filter_account_status(users, filters)
      query = filters[:q].to_s.strip
      return users if query.empty?

      pattern = "%#{Collavre::User.sanitize_sql_like(query, "!")}%"
      table = Collavre::User.arel_table
      users.where(table[:name].matches(pattern, "!").or(table[:email].matches(pattern, "!")))
    end

    def filter_account_status(users, filters)
      users = users.where(system_admin: filters[:admin] == "1") if %w[0 1].include?(filters[:admin])
      users = users.ai_agents if filters[:ai_agent] == "1"
      users = users.where(llm_vendor: [ nil, "" ]) if filters[:ai_agent] == "0"
      return users unless %w[0 1].include?(filters[:locked])

      cutoff = Collavre::SystemSetting.lockout_duration.ago
      if filters[:locked] == "1"
        return users.where("locked_at > ?", cutoff).or(users.where.not(admin_locked_at: nil))
      end

      users.where(admin_locked_at: nil).merge(users.where(locked_at: nil).or(users.where(locked_at: ..cutoff)))
    end

    def users_index_redirect_path
      requested_page = params[:page].to_i
      return users_path(user_filters) if requested_page <= 1

      total_pages = [ (filtered_users.count.to_f / USERS_PER_PAGE).ceil, 1 ].max
      redirect_page = [ requested_page, total_pages ].min
      users_path(user_filters.merge(page: redirect_page > 1 ? redirect_page : nil))
    end
  end
end
