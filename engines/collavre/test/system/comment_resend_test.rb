require_relative "../application_system_test_case"

class CommentResendTest < ApplicationSystemTestCase
  test "the composer confirms a repeated resend and follows the replacement" do
    user = User.create!(email: "resend@example.com", password: SystemHelpers::PASSWORD,
                        name: "Sender", email_verified_at: Time.current, notifications_enabled: false)
    creative = Creative.create!(description: "Resend chat", user: user)
    topic = creative.topics.create!(user: user, name: "deploy")
    comment = creative.comments.create!(user: user, topic: topic, content: "Deploy", resend_count: 2)
    sign_in_via_ui(user)
    visit collavre.creatives_path(id: creative.id, topic_id: topic.id)

    assert_selector '[data-submit-mode="resend"] .submit-resend-icon'
    field = find('#comments-popup textarea[data-comments--form-target="textarea"]')
    assert_equal "Deploy", field.value
    field.send_keys(:enter)
    assert_selector "#comment_#{comment.id}.resend-source"
    assert_selector "dialog button:focus", text: "Resend"
    page.send_keys(:escape)
    assert_no_selector ".resend-source"
    assert Comment.exists?(comment.id)

    field.send_keys(:enter)
    assert_selector "dialog button:focus", text: "Resend"
    page.send_keys(:enter)
    assert_selector '.comment-item[data-resend-count="3"]'
    assert_selector '[data-submit-mode="resend"] .submit-resend-icon'
    assert_not Comment.exists?(comment.id)
  end
end
