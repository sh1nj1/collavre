module Collavre
  class GoogleAuthController < ApplicationController
    include Collavre::SuccessfulAuthentication

    allow_unauthenticated_access only: :callback
    before_action -> { enforce_auth_provider!(:google) }, only: :callback
    before_action :refuse_admin_locked_account, only: :callback

    def callback
      auth = request.env["omniauth.auth"]
      user = Collavre::User.find_or_initialize_by(email: auth.info.email)
      if user.new_record?
        user.name = auth.info.name.presence || auth.info.email.split("@").first
        random_password = SecureRandom.hex(16)
        user.password = random_password
        user.password_confirmation = random_password
        user.email_verified_at = Time.current
      end

      if auth.info.image.present? && !user.avatar.attached? && user.avatar_url.blank?
        user.avatar_url = auth.info.image
      end

      # for personal google service (like google calendar)
      user.google_uid = auth.uid
      user.google_access_token = auth.credentials.token
      # Only update refresh_token if Google provides a new one
      # (Google doesn't always return refresh_token on re-authentication)
      if auth.credentials.refresh_token.present?
        user.google_refresh_token = auth.credentials.refresh_token
      end
      user.google_token_expires_at = Time.at(auth.credentials.expires_at) if auth.credentials.expires_at

      user.save! if user.new_record? || user.changed?

      # Ensure app calendar exists if the granted scope allows creating an app calendar
      begin
        ::GoogleCalendarService.new(user: user).ensure_app_calendar!
      rescue StandardError => e
        Rails.logger.error("Post-login calendar setup failed: #{e.message}")
      end

      apply_sign_in_params(user, request.env["omniauth.params"] || {})

      rotate_session_for(user)
      redirect_to after_authentication_url
    end

    private

    def refuse_admin_locked_account
      return unless Collavre::User.find_by(email: request.env["omniauth.auth"].info.email)&.admin_locked?

      redirect_to new_session_path, alert: I18n.t("collavre.users.sessions.new.account_locked_by_admin")
    end

    # What the sign-in button sent along to Google and back.
    def apply_sign_in_params(user, sign_in_params)
      timezone, invite_token = sign_in_params.values_at("timezone", "invite_token")
      user.update(timezone: timezone) if timezone.present? && user.timezone != timezone
      handle_invitation_for(user, invite_token) if invite_token.present?
    end
  end
end
