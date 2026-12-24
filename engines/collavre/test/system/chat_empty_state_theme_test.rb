require_relative "../application_system_test_case"

class ChatEmptyStateThemeTest < ApplicationSystemTestCase
  test "restore question mark uses the button foreground when muted text matches the background" do
    user = User.create!(email: "chat-theme@example.com", password: SystemHelpers::PASSWORD,
                        name: "Chat", email_verified_at: Time.current, notifications_enabled: false)
    creative = Creative.create!(description: "Empty chat", user: user)
    cards = Collavre::FeatureCardRegistry.for(creative: creative, topic: nil)
    user.update!(dismissed_notices: cards.map { |card| card.key.to_s })

    resize_window_to
    sign_in_via_ui(user)
    visit root_path
    row = find("#creative-#{creative.id}")
    row.hover
    row.find(".comments-btn").click
    button = find(".chat-empty-restore-btn", text: "?")
    button.execute_script(<<~JS)
      this.style.transition = "none"
      this.style.setProperty("--surface-btn", "#b93830")
      this.style.setProperty("--text-muted", "#b93830")
      this.style.setProperty("--text-on-btn", "#fff0e8")
    JS

    assert_equal "rgb(185, 56, 48)", button.evaluate_script("getComputedStyle(this).backgroundColor")
    assert_equal "rgb(255, 240, 232)", button.evaluate_script("getComputedStyle(this).color")
  end
end
