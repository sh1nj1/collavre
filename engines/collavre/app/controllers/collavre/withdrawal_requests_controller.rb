module Collavre
  class WithdrawalRequestsController < ApplicationController
    before_action :require_system_admin!, only: [ :hold, :approve ]
    before_action :load_review, only: [ :hold, :approve ]

    def create
      return head :forbidden if Current.user.ai_user?

      WithdrawalRequest.find_or_create_by!(user: Current.user)
      redirect_to settings_path, status: :see_other, notice: t("collavre.withdrawal.submitted")
    end

    def destroy
      removed = WithdrawalRequest.where(user: Current.user, id: params[:id]).delete_all
      return head :not_found unless removed == 1

      redirect_to settings_path, status: :see_other, notice: t("collavre.withdrawal.cancelled")
    end

    def hold
      changed = WithdrawalRequest.where(id: @withdrawal.id, held_at: nil).update_all(held_at: Time.current, updated_at: Time.current)
      return head :not_found unless changed == 1

      redirect_to users_path, status: :see_other, notice: t("collavre.withdrawal.held")
    end

    def approve
      @withdrawal.approve!
      redirect_to users_path, status: :see_other, notice: t("collavre.users.destroy.success")
    rescue ActiveRecord::RecordNotDestroyed, ActiveRecord::InvalidForeignKey
      redirect_to users_path, status: :see_other, alert: t("collavre.users.destroy.failure")
    end

    private

    def settings_path
      user_path(Current.user, tab: "security")
    end

    def load_review
      requests = WithdrawalRequest.where.not(user_id: Current.user.id)
      @withdrawal = if action_name == "approve" && params[:held] == "1"
        requests.where.not(held_at: nil).find_by(id: params[:id])
      else
        requests.find_by(id: params[:id], held_at: nil)
      end
      head :not_found unless @withdrawal
    end
  end
end
