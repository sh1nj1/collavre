require_relative "../application_system_test_case"

class AdminIntegrationsTest < ApplicationSystemTestCase
  test "shortcuts target visible groups without discarding pending edits" do
    admin = users(:one)
    admin.update!(password: SystemHelpers::PASSWORD, email_verified_at: Time.current)
    sign_in_via_ui(admin)
    visit collavre.admin_integrations_path

    headings = all("h3[id^='integration-']").map { |heading| "##{heading[:id]}" }
    shortcuts = all(".integration-shortcuts a")
    assert_equal headings, shortcuts.map { |link| link[:href].delete_prefix(page.current_url) }
    assert_selector ".settings-table .setting-hint", count: all(".settings-table tbody tr").size
    fill_in "integration_setting[default_mailer_from]", with: "sender@example.com"
    shortcuts.last.click
    assert_selector "h3:target", text: shortcuts.last.text
    assert_field "integration_setting[default_mailer_from]", with: "sender@example.com"
  end
end
