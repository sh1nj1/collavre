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
    # The list re-renders while a chat opens, first for the Inbox shown at home.
    # Style the page, not one button, and let Capybara retry on replaced nodes.
    page.execute_script(<<~JS)
      document.head.insertAdjacentHTML("beforeend", `<style>.chat-empty-restore-btn {
        transition: none !important;
        --surface-btn: #b93830; --text-muted: #b93830; --text-on-btn: #fff0e8;
      }</style>`)
    JS

    find("#comments-popup[data-creative-id='#{creative.id}'] .chat-empty-restore-btn", text: "?")
      .assert_matches_style("background-color" => "rgba(185, 56, 48, 1)", "color" => "rgba(255, 240, 232, 1)")
  end
end
