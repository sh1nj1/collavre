require_relative "../application_system_test_case"

class CommentEditSubmitIconTest < ApplicationSystemTestCase
  test "editing a comment swaps the send arrow for the edit icon" do
    user = User.create!(email: "edit-icon@example.com", password: SystemHelpers::PASSWORD,
                        name: "Editor", email_verified_at: Time.current, notifications_enabled: false)
    creative = Creative.create!(description: "Edit icon chat", user: user)
    comment = creative.comments.create!(user: user, content: "Needs a fix")
    sign_in_via_ui(user)
    visit collavre.creatives_path(id: creative.id, comment_id: comment.id)

    submit = '#comments-popup [data-comments--form-target="submit"]'
    assert_selector "#{submit}[aria-label='Send message'] .submit-send-icon"
    assert_no_selector "#{submit} .submit-edit-icon"

    assert_selector "#comment_#{comment.id} .edit-comment-btn", visible: :all
    page.execute_script("document.querySelector('#comment_#{comment.id} .edit-comment-btn').click()")
    assert_selector "#{submit}[data-submit-mode='edit'][aria-label='Update Comment'] .submit-edit-icon"
    assert_no_selector "#{submit} .submit-send-icon"

    find("#cancel-edit-btn").click
    assert_selector "#{submit}:not([data-submit-mode])[aria-label='Send message'] .submit-send-icon"
    assert_no_selector "#{submit} .submit-edit-icon"
  end
end
