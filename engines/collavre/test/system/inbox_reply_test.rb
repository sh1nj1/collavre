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

  test "a message's Reply button keeps the answer on that message after a newer notification" do
    user = User.create!(email: "inbox-pin@example.com", password: SystemHelpers::PASSWORD,
                        name: "Inbox owner", email_verified_at: Time.current, notifications_enabled: false)
    creative = Creative.create!(description: "Source chat", user: user)
    inbox = Creative.inbox_for(user)
    notify = lambda do |text|
      source = creative.comments.create!(user: user, content: text)
      inbox.comments.create!(topic: inbox.system_topic, content: "Notice: #{text}", skip_default_user: true,
                             quoted_comment: source)
    end
    older = notify.call("Older question")
    latest = notify.call("Latest question")
    sign_in_via_ui(user)
    visit collavre.creatives_path(id: inbox.id, topic_id: inbox.system_topic.id)
    indicator = '#comments-popup [data-comments--form-target="quoteIndicatorText"]'
    assert_selector indicator, text: "Notice: Latest question"
    assert_selector "#comment_#{latest.id}.inbox-reply-target"
    assert_no_selector "#comment_#{older.id} .sub-topic-comment-btn", visible: :all

    find("#comment_#{older.id}").hover
    find("#comment_#{older.id} .inbox-reply-comment-btn").click
    assert_selector indicator, text: "Notice: Older question"
    assert_selector '#comments-popup [data-comments--form-target="quoteCancelButton"]'

    newest = notify.call("Newest question")
    deliver_new_comment(newest)
    assert_selector "#comment_#{newest.id}"
    assert_selector indicator, text: "Notice: Older question"
    assert_selector ".comment-item.inbox-reply-target", count: 1
    assert_selector "#comment_#{older.id}.inbox-reply-target"
    page.execute_script(<<~JS)
      if (!document.querySelector('meta[name="csrf-token"]')) {
        document.head.appendChild(Object.assign(document.createElement("meta"), { name: "csrf-token" }))
      }
    JS
    find('#comments-popup textarea[name="comment[content]"]').set("Answer to the older one")
    find('#comments-popup [data-comments--form-target="submit"]').click
    assert_selector ".inbox-reply-sent", count: 1
    assert_equal older.quoted_comment, creative.comments.find_by!(content: "Answer to the older one").quoted_comment
    # The pin outlives the send; cancelling it returns to the latest notification.
    assert_selector indicator, text: "Notice: Older question"
    find('#comments-popup [data-comments--form-target="quoteCancelButton"]').click
    assert_selector indicator, text: "Notice: Newest question"

    # All Messages lists the System messages too: Reply opens the System topic there.
    find("#comments-popup .topic-all-messages").click
    assert_selector "#comments-popup .topic-all-messages.active"
    assert_no_selector indicator
    find("#comment_#{older.id}").hover
    find("#comment_#{older.id} .inbox-reply-comment-btn").click
    assert_no_selector "#comments-popup .topic-all-messages.active"
    assert_selector indicator, text: "Notice: Older question"
    assert_selector "#comment_#{older.id}.inbox-reply-target"
  end

  private

  # Hands the page the stream message a new comment broadcasts, so the test does
  # not depend on the cable delivering it within the wait.
  def deliver_new_comment(comment)
    html = ApplicationController.render(formats: [ :html ], partial: "collavre/comments/comment",
                                        locals: { comment: comment })
    page.execute_script(<<~JS, html)
      const stream = document.createElement('turbo-stream')
      stream.setAttribute('action', 'append')
      stream.setAttribute('target', 'comments-list')
      const template = document.createElement('template')
      template.innerHTML = arguments[0]
      stream.appendChild(template)
      window.Turbo.renderStreamMessage(stream.outerHTML)
    JS
  end
end
