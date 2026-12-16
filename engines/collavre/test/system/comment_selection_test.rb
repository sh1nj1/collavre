require_relative "../application_system_test_case"

class CommentSelectionTest < ApplicationSystemTestCase
  test "only the message title bar toggles selection when reading chat" do
    user = User.create!(email: "reader@example.com", password: SystemHelpers::PASSWORD,
                        name: "Reader", email_verified_at: Time.current, notifications_enabled: false)
    creative = Creative.create!(user: user, description: "Chat selection")
    comment = creative.comments.create!(user: user, content: "Copy this message")
    second = creative.comments.create!(user: user, content: "And this message")
    resize_window_to
    sign_in_via_ui(user)
    visit collavre.creatives_path
    within("#creative-#{creative.id}") { find(".comments-btn").click }

    row = "#comment_#{comment.id}"
    find("#{row} .comment-content").click
    assert_no_selector "#{row}.selected-for-move"
    find("#{row} .comment-byline strong").click
    assert_selector "#{row}.selected-for-move"
    find("#{row} .comment-content").click
    assert_selector "#{row}.selected-for-move"
    find("#{row} .comment-byline time").click
    assert_no_selector "#{row}.selected-for-move"

    first_text = find("#{row} .comment-content")
    last_text = find("#comment_#{second.id} .comment-content")
    page.driver.browser.action
        .move_to(first_text.native, 10 - first_text.native.size.width / 2, 0).click_and_hold
        .move_to(last_text.native, 50 - last_text.native.size.width / 2, 0).release.perform
    assert_selector "#{row}.selected-for-move"
    assert_selector "#comment_#{second.id}.selected-for-move"
    assert_includes page.evaluate_script("window.getSelection().toString()"), "message"
  end
end
