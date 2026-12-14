module CollavreGithub
  class AuthController < ApplicationController
    allow_unauthenticated_access only: :callback
    before_action -> { enforce_auth_provider!(:github) }, only: :callback

    def callback
      unless Current.user
        return redirect_to collavre.new_session_path, alert: I18n.t("collavre_github.auth.login_first")
      end

      auth = request.env["omniauth.auth"]
      account = CollavreGithub::Account.find_or_initialize_by(github_uid: auth.uid)
      account.user_id = Current.user.id if account.new_record?
      if account.user_id != Current.user.id || (account.new_record? && Current.user.github_account)
        return redirect_to collavre.creatives_path, alert: I18n.t("collavre_github.memberships.conflict")
      end

      store_fresh_token(account, auth)
      redirect_after_connection
    end

    def setup
      @creative_id = params[:creative_id]
      unless @creative_id.present?
        render plain: I18n.t("collavre_github.integration.missing_creative"), status: :bad_request
        return
      end

      @creative = Collavre::Creative.find_by(id: @creative_id)
      unless @creative
        render plain: I18n.t("collavre_github.integration.missing_creative"), status: :not_found
        return
      end

      unless @creative.has_permission?(Current.user, :admin)
        render plain: I18n.t("collavre_github.errors.forbidden"), status: :forbidden
        return
      end

      render layout: false
    end

    def store_creative
      session[:github_creative_id] = params[:creative_id]
      head :ok
    end

    private

    def redirect_after_connection
      creative_id = session.delete(:github_creative_id)
      membership_creative_id = request.env["omniauth.params"]&.fetch("membership_creative_id", nil)
      if membership_creative_id.present?
        redirect_to creative_memberships_path(membership_creative_id)
      elsif creative_id.present?
        redirect_to setup_auth_path(creative_id: creative_id)
      else
        redirect_to collavre.creatives_path, notice: I18n.t("collavre_github.auth.connected")
      end
    end

    # An existing account is updated under its row lock so a concurrent grant
    # cannot lend the old token after it was retired.
    def store_fresh_token(account, auth)
      update = lambda do
        account.assign_fresh_token(auth.credentials.token)
        account.assign_attributes(login: auth.info.nickname, name: auth.info.name, avatar_url: auth.info.image)
        account.save!
      end
      account.new_record? ? update.call : account.with_lock(&update)
    end
  end
end
