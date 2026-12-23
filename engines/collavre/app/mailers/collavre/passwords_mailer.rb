module Collavre
  class PasswordsMailer < ApplicationMailer
    helper Collavre::Engine.routes.url_helpers

    def reset(user)
      @user = user
      I18n.with_locale(user.locale.presence || I18n.locale) do
        @valid_for = ActionController::Base.helpers.distance_of_time_in_words(user.password_reset_token_expires_in)
        mail subject: t("collavre.passwords.mailer.subject"), to: user.email
      end
    end
  end
end
