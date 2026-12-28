require_relative "../application_system_test_case"

class InboxAttentionTest < ApplicationSystemTestCase
  setup do
    resize_window_to
    user = User.create!(email: "attention-owner@example.com", password: SystemHelpers::PASSWORD,
                        name: "Attention owner", email_verified_at: Time.current, notifications_enabled: false)
    agent = User.create!(email: "attention-agent@example.com", password: SystemHelpers::PASSWORD,
                         name: "Astra", llm_vendor: "openai", searchable: true)
    creative = Creative.create!(description: "Release planning", user: user)
    topic = creative.topics.create!(name: "Work", user: user)
    CreativeShare.create!(creative: creative, user: agent, permission: :write, shared_by: user)
    draft = topic.comments.create!(creative: creative, user: user, content: "Draft", skip_dispatch: true)
    @approval = notify(topic, agent, approver: user, content: "Deploy to production?",
      action: { action: "claude_channel_permission", kind: "approval_request", request_id: "attention-gate" }.to_json)
    notify(topic, agent, quoted_comment: draft, review_type: :question, content: "@#{user.name}: nine or three?")
    notify(topic, agent, content: "@#{user.name}: benchmark report is done")

    sign_in_via_ui(user)
    @topic = topic
    @user = user
  end

  test "mobile attention filters fit on one row with native selectors" do
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
      width: 375, height: 812, deviceScaleFactor: 1, mobile: true)
    visit collavre.creatives_path
    ensure_csrf_meta
    find(".mobile-only .inbox-menu-btn", text: "Inbox").click
    assert_selector ".attention-picker svg", count: 2
    assert_selector ".attention-short-label", text: "Done"
    assert_no_selector ".attention-full-label"
    assert page.evaluate_script(<<~JS)
      (() => {
        const row = document.querySelector(".attention-filters")
        const controls = [...row.children]
        return row.scrollWidth <= row.clientWidth &&
          controls.every(el => el.offsetTop === controls[0].offsetTop)
      })()
    JS
    within ".attention-item.kind-approval" do
      later = find(".attention-snooze summary")
      %w[approve deny].each do |decision|
        button = find(".#{decision}-comment-btn")
        assert_equal button.native.size.height, later.native.size.height
        assert_equal button.style("font-size", "padding"), later.style("font-size", "padding")
      end
      later.click
      assert_selector ".attention-snooze-menu button", minimum: 3
      # The native details element opens before its toggle handler positions the menu.
      assert_selector ".attention-snooze-menu" do |menu|
        menu.evaluate_script(<<~JS)
          (() => {
            const bounds = this.getBoundingClientRect()
            const list = this.closest(".attention-list").getBoundingClientRect()
            return bounds.left >= list.left && bounds.right <= list.right && bounds.bottom <= list.bottom
          })()
        JS
      end
      find(".attention-snooze-menu button", text: "Tomorrow morning").click
    end
    assert_no_selector ".attention-item.kind-approval"
    find(".attention-filter[data-state='done']").click
    assert_selector ".attention-picker svg", count: 1
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "notice headers toggle selection and clicking outside dismisses the reply" do
    visit collavre.creatives_path
    ensure_csrf_meta
    find("#inbox-menu-btn").click
    notice = find(".inbox-notice", text: "benchmark report is done")
    header = notice.find(".comment-byline")
    header.click
    assert_selector ".notice-heading [data-attention-action='delete']", text: "(1)"
    header.click
    assert_no_selector ".notice-heading [data-attention-action='delete']"

    notice.hover
    notice.find(".inbox-reply-comment-btn").click
    find("#new-comment-form .comment-quote-indicator-text").click
    assert_selector "#new-comment-form"
    find(".notice-heading strong").click
    assert_no_selector "#new-comment-form"
    assert_no_selector ".notice-heading [data-attention-action='delete']"
  end

  test "choosing a mention suggestion keeps the reply being written" do
    visit collavre.creatives_path
    ensure_csrf_meta
    find("#inbox-menu-btn").click
    notice = find(".inbox-notice", text: "benchmark report is done")
    notice.hover
    notice.find(".inbox-reply-comment-btn").click
    find("#new-comment-form textarea").send_keys("Thanks @Ast")
    find("#mention-menu li", text: "Astra").click
    assert_selector "#new-comment-form .comment-quote-indicator", text: "Astra mentioned you"
    assert_match(/\AThanks @Astra/, find("#new-comment-form textarea").value)
  end

  test "shared actions work on notices and editing keeps the sent reply in its topic" do
    visit collavre.creatives_path
    ensure_csrf_meta
    find("#inbox-menu-btn").click
    notice = find(".inbox-notice", text: "benchmark report is done")
    notice.hover
    notice.find(".copy-comment-link-btn").click
    assert_selector ".inbox-notice .comment-copy-notice"
    notice.find(".inbox-reply-comment-btn").click
    find("#new-comment-form textarea").set("Thanks for the report")
    find("#new-comment-form button[type='submit']").click
    sent = find(".inbox-notice", text: "Thanks for the report")
    reply = Comment.find(sent.find(".comment-item")["data-comment-id"])
    topic_id = reply.topic_id
    sent.hover
    sent.find(".convert-comment-btn").click
    find("dialog .modal-dialog-btn-secondary").click
    sent.hover
    sent.find(".edit-comment-btn").click
    assert_field "comment[content]", with: "Thanks for the report"
    find("#new-comment-form textarea").set("Thanks for the update")
    find("#new-comment-form button[type='submit']").click
    assert_no_selector "#new-comment-form"
    assert_selector ".inbox-notice", text: "Thanks for the update"
    assert_equal topic_id, reply.reload.topic_id
  end

  test "the inbox opens on what needs attention and settles it in place" do
    visit collavre.creatives_path
    ensure_csrf_meta
    find("#inbox-menu-btn", text: "Inbox").click

    assert_selector ".topic-attention.active .topic-unread-badge", text: "2"
    assert_selector ".attention-pane .attention-item", count: 2
    assert_no_selector "#comments-list", visible: true
    assert_selector ".attention-item.kind-approval .pending-label", text: "Awaiting approval"
    assert_selector ".attention-item.kind-question .attention-age"
    assert_selector ".attention-item.kind-approval .attention-quote", text: "Deploy to production?"

    assert_selector "#desktop-inbox-attention-badge", text: "2"

    assert_no_selector ".attention-picker svg"
    find(".attention-item.kind-question .attention-snooze summary").click
    find(".attention-item.kind-question .attention-snooze-menu button", text: "Tomorrow morning").click
    assert_selector ".attention-pane .attention-item", count: 1
    assert_selector "#desktop-inbox-attention-badge", text: "1"
    find(".attention-filter[data-state='snoozed']").click
    find(".attention-item.kind-question button", text: "Show now").click
    find(".attention-filter[data-state='pending']").click
    assert_selector ".attention-pane .attention-item", count: 2

    find(".attention-item.kind-approval .approve-comment-btn").click
    assert_selector ".attention-pane .attention-item", count: 1
    assert_selector ".topic-attention .topic-unread-badge", text: "1"
    assert @approval.reload.action_executed_at.present?

    find(".attention-filter[data-state='done']").click
    assert_selector ".attention-item.attention-done .approved-label", text: "Approved"
    find(".attention-kind").select("Question")
    assert_selector ".attention-empty", text: "No items of the selected type."
    find(".attention-kind").select("All types")

    find(".attention-filter[data-state='pending']").click
    find(".attention-item.kind-question [data-attention-action='reply']").click
    assert_selector "#comment-private:disabled"
    assert_selector "#search-comments-btn:disabled"
    reply_layout = toolbar_layout
    assert_selector "#new-comment-form .comment-quote-indicator", text: "Astra mentioned you"
    assert_selector ".attention-pane .attention-item", count: 1
    find("#new-comment-form .comment-quote-cancel").click
    assert_no_selector "#new-comment-form", visible: true
    find(".attention-item.kind-question [data-attention-action='reply']").click
    find("#new-comment-form textarea").set("Go with nine")
    find("#new-comment-form button[type='submit']").click
    assert_selector ".attention-all-clear", text: "You're all caught up"
    assert_no_selector ".topic-attention .topic-unread-badge", visible: true
    assert_no_selector "#desktop-inbox-attention-badge", visible: true
    assert @topic.comments.exists?(user: @user, content: "Go with nine")

    assert_no_selector "#comment-topics .topic-tag", text: "System"
    assert_selector "#desktop-inbox-badge", visible: true
    find(".attention-filter[data-state='all']").click
    assert_selector ".inbox-notice.unread", text: "benchmark report is done"
    assert_selector ".inbox-notice .inbox-reply-sent", text: "Sent"
    find(".inbox-notice", text: "Go with nine").hover
    find(".inbox-notice .inbox-reply-sent").ancestor(".comment-item").find(".inbox-reply-comment-btn").click
    assert_selector "#new-comment-form .comment-quote-indicator", text: "Go with nine"
    find("#new-comment-form .comment-quote-cancel").click
    # The last visible notice clears automatically, including the read-all control.
    assert_no_selector ".notice-heading [data-attention-action=read]"
    assert_no_selector ".inbox-notice.unread"
    assert_no_selector "#desktop-inbox-badge", visible: true
    find(".topic-attention").click
    assert_no_selector ".attention-pane", visible: true
    assert_selector "#comment-private:enabled"
    assert_selector "#search-comments-btn:enabled"
    assert_equal toolbar_layout, reply_layout
  end

  test "scrolling the attention topic appends the next page without moving back to the top" do
    19.times do |i|
      notify(@topic, @approval.user, approver: @user, content: "Request #{i}",
        action: { action: "claude_channel_permission", kind: "approval_request", request_id: "scroll-#{i}" }.to_json)
    end
    visit collavre.creatives_path
    ensure_csrf_meta
    find("#inbox-menu-btn").click
    assert_selector ".attention-item", count: 20
    assert_match %r{/comments.*topic_id=}, find("#inbox-attention-list[complete]")[:src]
    page.execute_script("const list = document.querySelector('#inbox-attention-list'); list.scrollTop = list.scrollHeight")
    assert_selector ".attention-item", count: 21
    assert_selector ".attention-item", text: "Request 18"
    assert_operator page.evaluate_script("document.querySelector('#inbox-attention-list').scrollTop"), :>, 0
  end

  private

  def toolbar_layout
    page.evaluate_script(<<~JS)
      (() => {
        const row = document.querySelector("#new-comment-form .comment-bottom")
        const controls = row.querySelectorAll(":scope > label, .comment-actions > button")
        return Array.from(controls).filter(el => el.getClientRects().length).map(el => [
          el.id, el.offsetLeft, el.getBoundingClientRect().top - row.getBoundingClientRect().top
        ])
      })()
    JS
  end

  def notify(topic, agent, attributes)
    comment = topic.comments.create!(creative: topic.creative, user: agent, skip_dispatch: true,
      skip_create_notifications: true, **attributes)
    comment.deliver_notifications("created", comment.notification_event)
    comment
  end

  # Rails omits the CSRF meta tag when forgery protection is disabled in tests.
  def ensure_csrf_meta
    page.execute_script(<<~JS)
      if (!document.querySelector('meta[name="csrf-token"]')) {
        document.head.appendChild(Object.assign(document.createElement("meta"), { name: "csrf-token" }))
      }
    JS
  end
end
