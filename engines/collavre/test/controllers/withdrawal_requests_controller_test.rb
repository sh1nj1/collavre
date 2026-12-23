require "test_helper"

class WithdrawalRequestsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:one)
    @user = users(:two)
  end

  test "request is personal, repeatable and cancellable before deletion" do
    sign_in_as(@user, password: "password")
    get collavre.user_path(@user, tab: "security")
    assert_select "form[action=?]", collavre.withdrawal_requests_path
    assert_difference("Collavre::WithdrawalRequest.count", 1) do
      2.times { post collavre.withdrawal_requests_path, params: { user_id: @admin.id } }
    end
    follow_redirect!
    request_record = @user.reload.withdrawal_request
    assert_select "form[action=?]", collavre.withdrawal_request_path(request_record)
    delete collavre.withdrawal_request_path(request_record)
    assert_response :see_other
    assert_nil @user.reload.withdrawal_request
    assert @user.sessions.exists?
  end

  test "a concurrent duplicate submission reuses the winning request" do
    sign_in_as(@user, password: "password")
    winner = nil
    # Commit a competing request between the controller's lookup and its insert.
    race = lambda do |event|
      next if winner || !event.payload[:sql].match?(/\ASELECT.*FROM "withdrawal_requests"/m)

      winner = :inserting
      winner = Collavre::WithdrawalRequest.create!(user: @user)
    end
    ActiveSupport::Notifications.subscribed(race, "sql.active_record") do
      post collavre.withdrawal_requests_path
    end
    assert_redirected_to collavre.user_path(@user, tab: "security")
    assert_equal [ winner ], Collavre::WithdrawalRequest.where(user: @user).to_a
  end

  test "only admins can review and nobody can approve their own request" do
    record = Collavre::WithdrawalRequest.create!(user: @admin)
    sign_in_as(@user, password: "password")
    delete collavre.withdrawal_request_path(record)
    assert_response :not_found
    patch collavre.hold_withdrawal_request_path(record)
    assert_response :not_found
    delete collavre.approve_withdrawal_request_path(record)
    assert_response :not_found
    sign_in_as(@admin, password: "password")
    delete collavre.approve_withdrawal_request_path(record)
    assert_response :not_found
    assert_nil record.reload.held_at
  end

  test "admin review preserves data on hold and stale approvals fail" do
    record = Collavre::WithdrawalRequest.create!(user: @user)
    creative = Creative.create!(user: @user, description: "Keep until approved")
    @user.sessions.create!
    sign_in_as(@admin, password: "password")
    get collavre.users_path
    assert_select "form[action=?]", collavre.hold_withdrawal_request_path(record)
    patch collavre.hold_withdrawal_request_path(record)
    assert record.reload.held_at
    delete collavre.user_path(@user)
    assert_equal I18n.t("collavre.withdrawal.review_required"), flash[:alert]
    delete collavre.approve_withdrawal_request_path(record, held: 0)
    assert_response :not_found
    assert @user.sessions.exists?
    assert Creative.exists?(creative.id)
    delete collavre.approve_withdrawal_request_path(record, held: 1)
    assert_response :see_other
    assert_not Collavre::User.exists?(@user.id)
    assert_not Collavre::Session.exists?(user_id: @user.id)
    assert_not Collavre::WithdrawalRequest.exists?(record.id)
  end

  test "a pending request can be approved without a hold" do
    record = Collavre::WithdrawalRequest.create!(user: @user)
    sign_in_as(@admin, password: "password")
    delete collavre.approve_withdrawal_request_path(record, held: 0)
    assert_response :see_other
    assert_not Collavre::User.exists?(@user.id)
  end

  test "an old review cannot delete after cancellation and resubmission" do
    old = Collavre::WithdrawalRequest.create!(user: @user)
    old.destroy!
    current = Collavre::WithdrawalRequest.create!(user: @user)
    sign_in_as(@admin, password: "password")
    delete collavre.approve_withdrawal_request_path(old)
    assert_response :not_found
    assert_equal current, @user.reload.withdrawal_request
  end
end
