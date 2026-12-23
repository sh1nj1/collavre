require "test_helper"

class AdminAccountLockTest < ActionDispatch::IntegrationTest
  include ActionCable::TestHelper

  setup do
    @user = users(:two)
    @user.update!(email_verified_at: Time.current)
  end

  test "locking ends existing sessions and closes live connections" do
    @user.sessions.create!(ip_address: "127.0.0.1", user_agent: "test")
    channel = ActionCable.server.remote_connections.where(current_user: @user).send(:internal_channel)

    assert_broadcasts(channel, 1) { @user.lock_account! }

    assert_empty @user.sessions.reload
  end

  test "an administrator lock outlasts the failed-login window until unlocked" do
    @user.lock_account!

    travel Collavre::SystemSetting.lockout_duration + 1.day do
      assert_predicate @user.reload, :locked?
      assert_equal 0, @user.remaining_lockout_time
      sign_in_with_password
      assert_redirected_to collavre.new_session_path
      assert_equal I18n.t("collavre.users.sessions.new.account_locked_by_admin"), flash[:alert]

      @user.unlock_account!
      assert_not_predicate @user.reload, :locked?
      assert_difference("@user.sessions.count", 1) { sign_in_with_password }
    end
  end

  test "a failed-login lock still names the remaining minutes" do
    @user.update_columns(locked_at: Time.current)
    freeze_time do
      sign_in_with_password
      minutes = (@user.reload.remaining_lockout_time / 60.0).ceil
      assert_equal I18n.t("collavre.users.sessions.new.account_locked", minutes: minutes), flash[:alert]
    end
  end

  test "the locked filter includes administrator locks" do
    @user.lock_account!
    @user.update_columns(admin_locked_at: 1.year.ago)
    admin = users(:one)
    admin.update!(system_admin: true, email_verified_at: Time.current)
    sign_in_as(admin, password: "password")

    get collavre.users_path, params: { q: @user.email, locked: "1" }
    assert_select "form[action*=?]", "/users/#{@user.id}/unlock"

    get collavre.users_path, params: { q: @user.email, locked: "0" }
    assert_select "form[action*=?]", "/users/#{@user.id}/", count: 0
  end

  private

  def sign_in_with_password
    post collavre.session_path, params: { email: @user.email, password: "password" }
  end
end
