require_relative "../application_system_test_case"

class CommentSelectionTest < ApplicationSystemTestCase
  test "only the message title bar toggles selection when reading chat" do
    user = User.create!(email: "reader@example.com", password: SystemHelpers::PASSWORD,
                        name: "Reader", email_verified_at: Time.current, notifications_enabled: false)
    creative = Creative.create!(user: user, description: "Chat selection")
    comment = creative.comments.create!(user: user, content: "Copy this message")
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
  end
end
