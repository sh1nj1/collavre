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

  test "moving messages ignores Enter on an unknown name and asks before moving" do
    user = User.create!(email: "mover@example.com", password: SystemHelpers::PASSWORD,
                        name: "Mover", email_verified_at: Time.current, notifications_enabled: false)
    creative = Creative.create!(user: user, description: "Move source")
    target = Creative.create!(user: user, description: "Move destination")
    comment = creative.comments.create!(user: user, content: "Keep me here")
    resize_window_to
    sign_in_via_ui(user)
    visit collavre.creatives_path
    # Rails omits the CSRF meta tag when forgery protection is disabled in tests.
    page.execute_script(<<~JS)
      const meta = document.createElement("meta")
      meta.name = "csrf-token"
      meta.content = "test"
      document.head.append(meta)
    JS
    within("#creative-#{creative.id}") { find(".comments-btn").click }
    find("#comment_#{comment.id} .comment-byline strong").click
    find(".selection-action-move").click

    within("#link-creative-modal") do
      assert_selector ".link-tree-row.active"
      find("input").send_keys("no such topic", :enter)
      assert_selector ".link-popup-message"
      assert_no_selector "[data-pick-row]"
    end
    assert_no_selector ".confirm-dialog-message"

    within("#link-creative-modal") do
      find("input").set("Move destination")
      find(".link-result-item", text: "Move destination").click
    end
    confirmation = I18n.t("collavre.comments.move_confirm").sub("{count}", "1").sub("{target}", "Move destination")
    assert_selector ".confirm-dialog-message", text: confirmation
    find(".modal-dialog-btn-secondary").click
    assert_no_selector ".confirm-dialog-message"
    assert_selector "#comment_#{comment.id}.selected-for-move"
    assert_equal creative.id, comment.reload.creative_id

    find(".selection-action-move").click
    within("#link-creative-modal") do
      find("input").set("Move destination")
      find(".link-result-item", text: "Move destination").click
    end
    find(".modal-dialog-btn-primary").click
    assert_no_selector "#comment_#{comment.id}"
    assert_equal target.id, comment.reload.creative_id
  end
end
