require "test_helper"

class PasswordsControllerTest < ActionDispatch::IntegrationTest
  setup { @user = User.create!(email: "reset@collavre.test", password: TEST_PASSWORD, name: "Reset", locale: "ko") }

  test "requesting a reset mails the link in the user's language" do
    ActionMailer::Base.deliveries.clear
    post collavre.passwords_path, params: { email: @user.email }

    assert_redirected_to collavre.new_session_path
    mail = ActionMailer::Base.deliveries.sole
    assert_equal I18n.t("collavre.passwords.mailer.subject", locale: :ko), mail.subject
    [ mail.text_part, mail.html_part ].each do |part|
      body = part.body.decoded.force_encoding("UTF-8")
      assert_includes body, I18n.t("collavre.passwords.mailer.intro", locale: :ko, duration: "15분")
      assert_match %r{/passwords/[^/]+/edit}, body
    end
  end

  test "a rejected password reports the actual reason" do
    token = @user.password_reset_token
    patch collavre.password_path(token), params: { password: "abc", password_confirmation: "abc" }

    assert_redirected_to collavre.edit_password_path(token)
    record = User.new(password: "abc", password_confirmation: "abc").tap(&:valid?)
    assert_includes flash[:alert], record.errors.full_messages_for(:password).first
  end

  test "a valid password is saved and an invalid link is refused" do
    patch collavre.password_path(@user.password_reset_token), params: { password: "newpassword1", password_confirmation: "newpassword1" }
    assert_redirected_to collavre.new_session_path
    assert @user.reload.authenticate("newpassword1")

    get collavre.edit_password_path("bogus")
    assert_redirected_to collavre.new_password_path
    assert_equal I18n.t("collavre.passwords.invalid_link"), flash[:alert]
  end
end
