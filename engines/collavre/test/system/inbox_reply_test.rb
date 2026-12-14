require_relative "../application_system_test_case"

class InboxReplyTest < ApplicationSystemTestCase
  test "System links open the original and the delivered reply" do
    user = User.create!(email: "inbox-reply@example.com", password: SystemHelpers::PASSWORD,
                        name: "Inbox owner", email_verified_at: Time.current, notifications_enabled: false)
    creative = Creative.create!(description: "Source chat", user: user)
    original = creative.comments.create!(user: user, content: "Original message")
    inbox = Creative.inbox_for(user)
    alarm = inbox.comments.create!(topic: inbox.system_topic, content: "Notification", skip_default_user: true,
                                   quoted_comment: original)
    sign_in_via_ui(user)
    path = collavre.creatives_path(id: inbox.id, comment_id: alarm.id)
    visit path
    assert_selector "#comment_#{alarm.id} .inbox-chat-links a"
    assert_selector '[data-submit-mode="inbox-reply"][aria-label="Reply"] .submit-send-icon'
    # Rails omits the CSRF meta tag when forgery protection is disabled in tests.
    page.execute_script(<<~JS)
      if (!document.querySelector('meta[name="csrf-token"]')) {
        document.head.appendChild(Object.assign(document.createElement("meta"), { name: "csrf-token" }))
      }
    JS
    find('#comments-popup textarea[name="comment[content]"]').set("My inbox answer")
    find('#comments-popup [data-comments--form-target="submit"]').click
    assert_selector ".inbox-reply-sent", count: 1
    delivered = creative.comments.find_by!(content: "My inbox answer")
    find(".inbox-reply-sent + a").click
    assert_selector "#comment_#{delivered.id}", text: "My inbox answer"

    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
      width: 390, height: 800, deviceScaleFactor: 1, mobile: false)
    visit path
    assert_selector ".inbox-reply-sent", count: 1
    find("#comment_#{alarm.id} .inbox-chat-links a").click
    assert_selector "#comment_#{original.id}", text: "Original message"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end
