require "test_helper"

class GoogleAuthTest < ActionDispatch::IntegrationTest
  setup do
    OmniAuth.config.test_mode = true
  end

  teardown do
    OmniAuth.config.mock_auth[:google_oauth2] = nil
    OmniAuth.config.test_mode = false
  end

  test "sets avatar url when user lacks uploaded avatar" do
    image_url = "https://example.com/avatar.jpg"

    auth_hash = OmniAuth::AuthHash.new(
      provider: "google_oauth2",
      uid: "12345",
      info: OmniAuth::AuthHash.new(
        email: "user@example.com",
        name: "Test User",
        image: image_url
      ),
      credentials: OmniAuth::AuthHash.new(
        token: "test_token",
        refresh_token: "test_refresh_token",
        expires_at: Time.now.to_i + 3600
      )
    )

    OmniAuth.config.mock_auth[:google_oauth2] = auth_hash

    post "/auth/google_oauth2/callback"

    user = User.order(:created_at).last
    assert_equal image_url, user.avatar_url
    refute user.avatar.attached?
  end

  test "signing in with Google accepts the invitation" do
    OmniAuth.config.mock_auth[:google_oauth2] = OmniAuth::AuthHash.new(
      provider: "google_oauth2", uid: "777",
      info: { email: "invited-google@example.com", name: "Invited" },
      credentials: { token: "t", refresh_token: "r", expires_at: 1.hour.from_now.to_i }
    )
    creative = Creative.create!(user: users(:one), description: "Invited by link")
    token = Invitation.create!(inviter: users(:one), creative: creative, permission: :read).generate_token_for(:invite)

    get collavre.new_user_path(invite_token: token)
    assert_select "form[action='/auth/google_oauth2'] input[name=invite_token][value=?]", token
    get collavre.new_session_path(invite_token: token)
    assert_select "form[action='/auth/google_oauth2'] input[name=invite_token][value=?]", token

    post "/auth/google_oauth2", params: { invite_token: token }
    follow_redirect!

    assert creative.has_permission?(User.find_by!(email: "invited-google@example.com"), :read)
  end

  test "an administrator lock blocks Google sign-in without touching the account" do
    user = users(:two)
    user.lock_account!
    OmniAuth.config.mock_auth[:google_oauth2] = OmniAuth::AuthHash.new(
      provider: "google_oauth2", uid: "locked-uid",
      info: { email: user.email, name: "Locked" },
      credentials: { token: "t", refresh_token: "r", expires_at: 1.hour.from_now.to_i }
    )

    assert_no_difference("Session.count") { post "/auth/google_oauth2/callback" }

    assert_redirected_to collavre.new_session_path
    assert_equal I18n.t("collavre.users.sessions.new.account_locked_by_admin"), flash[:alert]
    assert_not_equal "locked-uid", user.reload.google_uid
  end
end
