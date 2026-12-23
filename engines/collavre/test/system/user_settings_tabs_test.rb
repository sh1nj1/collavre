require_relative "../application_system_test_case"

class UserSettingsTabsTest < ApplicationSystemTestCase
  test "save each settings tab independently and keep the selected tab" do
    user = users(:two)
    user.update!(password: SystemHelpers::PASSWORD, email_verified_at: Time.current,
                 calendar_id: "original", justify_creative_descriptions: false)
    Capybara.using_wait_time(10) { sign_in_via_ui(user) }
    visit collavre.user_path(user, tab: "unknown")
    assert_selector ".tab-button", count: 5
    fill_in "user_name", with: "Updated", fill_options: { clear: :backspace }
    save_tab("profile")
    assert_equal "Updated", user.reload.name
    find('[data-tabs-tab-param="display"]').click
    check "user_justify_creative_descriptions"
    save_tab("display")
    assert user.reload.justify_creative_descriptions?
    assert_equal "original", user.calendar_id
    find('[data-tabs-tab-param="notifications"]').click
    fill_in "user_calendar_id", with: "changed", fill_options: { clear: :backspace }
    save_tab("notifications")
    assert_equal "changed", user.reload.calendar_id
    assert user.justify_creative_descriptions?
    assert_equal "Updated", user.name
    find('[data-tabs-tab-param="security"]').click
    assert_selector ".tab-panel.active .setting-hint", count: 5
    find('[data-tabs-tab-param="contacts"]').click
    assert_selector ".contacts-view-switcher"
  end

  test "request and cancel account deletion from security settings" do
    user = users(:two)
    user.update!(password: SystemHelpers::PASSWORD, email_verified_at: Time.current)
    Capybara.using_wait_time(10) { sign_in_via_ui(user) }
    visit collavre.user_path(user, tab: "security")
    click_button I18n.t("collavre.withdrawal.request")
    assert_text I18n.t("collavre.withdrawal.confirm")
    find(".modal-dialog-btn-primary").click
    assert_text I18n.t("collavre.withdrawal.pending")
    assert_selector ".withdrawal-settings time[datetime]"
    assert_text I18n.t("collavre.withdrawal.waiting_hint")
    click_button I18n.t("collavre.withdrawal.cancel")
    assert_button I18n.t("collavre.withdrawal.request")
    assert_nil user.reload.withdrawal_request
  end

  test "admin can hold a request and confirm deletion later" do
    admin = users(:one)
    user = users(:two)
    Collavre::WithdrawalRequest.create!(user: user)
    admin.update!(password: SystemHelpers::PASSWORD, email_verified_at: Time.current)
    Capybara.using_wait_time(10) { sign_in_via_ui(admin) }
    visit collavre.users_path
    assert_selector ".withdrawal-warning li", count: 3
    assert_selector ".withdrawal-row", text: user.email
    click_button I18n.t("collavre.withdrawal.hold")
    assert_text I18n.t("collavre.withdrawal.held")
    assert_selector ".withdrawal-status .is-held", text: I18n.t("collavre.withdrawal.held")
    assert_no_button I18n.t("collavre.withdrawal.hold")
    click_button I18n.t("collavre.withdrawal.approve")
    assert_text I18n.t("collavre.withdrawal.confirm_delete", email: user.email)
    find(".modal-dialog-btn-danger").click
    assert_no_button I18n.t("collavre.withdrawal.approve")
    assert_not Collavre::User.exists?(user.id)
  end

  private

  def save_tab(tab)
    page.execute_script("document.body.dataset.beforeSave = 1")
    within(".tab-panel.active") { find('input[type="submit"]').click }
    assert_no_selector "body[data-before-save]"
    assert_text I18n.t("collavre.users.profile_updated")
    assert_selector ".tab-panel.active[data-tab-name='#{tab}']"
    assert_no_selector "html[aria-busy=true]"
  end
end
