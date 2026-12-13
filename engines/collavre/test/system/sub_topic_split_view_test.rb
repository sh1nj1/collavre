require_relative "../application_system_test_case"

class SubTopicSplitViewTest < ApplicationSystemTestCase
  PASSAGE = "Second item to discuss, long enough that the sub-topic name cannot hold all of it".freeze

  setup do
    @user = User.create!(
      email: "sub-topic-split@example.com",
      password: SystemHelpers::PASSWORD,
      name: "SubTopicUser",
      email_verified_at: Time.current,
      notifications_enabled: false
    )
    @creative = Creative.create!(description: "Plan", user: @user)
    @main = @creative.main_topic(fallback_user: @user)
    filler = Array.new(30) { |index| "Paragraph #{index + 1} of the plan." }
    @original = @creative.comments.create!(
      content: [ *filler, PASSAGE, "Closing paragraph." ].join("\n\n"),
      user: @user, topic: @main, skip_dispatch: true
    )
    @sub_topic, = Collavre::Topics::SubTopicStarter.new(
      creative: @creative, user: @user, comment: @original, quote: PASSAGE
    ).call
    @reply = @creative.comments.create!(content: "A reply inside the sub-topic", user: @user, topic: @sub_topic,
                                        skip_dispatch: true)

    resize_window_to(1400, 900)
    sign_in_via_ui(@user)
  end

  def open_chat
    visit collavre.creatives_path(id: @creative.id, open_comments: true)
    assert_docked_comments_loaded
    assert_selector "#comment-topics .topic-tag[data-id='#{@main.id}']"
    # The bars above the strip load on their own; wait until the strip stops moving.
    assert_selector "#comment-participants .comment-presence-avatar", wait: 10
  end

  def open_sub_topic_from_badge
    find("#comment-topics .topic-tag[data-id='#{@main.id}'] .topic-sub-count").click
    assert_selector "#comments-popup #sub-topic-list-modal", visible: :visible
    find("#sub-topic-list-modal .sub-topic-list-item", text: PASSAGE).click
    assert_selector ".sub-topic-crumb .sub-topic-crumb-name", text: @sub_topic.name
  end

  # The chat slides into place when it opens. A list opened mid-slide is placed
  # against where the chip was, so wait until the chip stops moving.
  def wait_for_chat_to_settle
    top = -> { page.evaluate_script("document.querySelector('#comment-topics .topic-tag.active').getBoundingClientRect().top") }
    previous = nil
    20.times do
      current = top.call
      break if current == previous

      previous = current
      sleep 0.1
    end
  end

  test "sub-topics are listed behind their topic's badge instead of the strip" do
    open_chat

    assert_no_selector "#comment-topics .topic-tag[data-id='#{@sub_topic.id}']"
    # The strip re-renders when counts refresh, so look the badge up each time
    # instead of holding on to an element that may be replaced.
    badge = "#comment-topics .topic-tag[data-id='#{@main.id}'] .topic-sub-count"
    assert_selector badge, text: "↳ 1"
    assert_selector ".sub-topic-crumb", visible: :hidden

    wait_for_chat_to_settle
    find(badge).click
    # The list hangs below the chip, so the badge stays reachable.
    assert_selector "#sub-topic-list-modal", visible: :visible do |modal|
      page.evaluate_script(<<~JS, modal)
        arguments[0].getBoundingClientRect().top >=
          document.querySelector('#comment-topics .topic-tag.active').getBoundingClientRect().bottom
      JS
    end
    within "#sub-topic-list-modal" do
      assert_selector ".sub-topic-list-item", count: 1
      assert_selector ".sub-topic-list-item-quote", text: PASSAGE
      assert_selector ".sub-topic-list-item-count", text: "1"
    end
    page.save_screenshot(Rails.root.join("tmp/screenshots/sub_topic_list.png")) if ENV["SHOTS"]
    # Pressing the badge again closes the list instead of reopening it.
    find(badge).click
    assert_no_selector "#sub-topic-list-modal", visible: :visible

    # The topic list keeps to the topics the user named.
    find("#comments-popup .topic-list-btn").click
    within "#topic-list-modal" do
      assert_selector ".topic-list-item", text: "Main"
      assert_no_selector ".topic-list-item", text: @sub_topic.name
    end
  end

  test "an open sub-topic keeps the original message beside its own messages" do
    open_chat
    open_sub_topic_from_badge

    # The topic's chip stands for the open sub-topic.
    assert_selector "#comment-topics .topic-tag.active[data-id='#{@main.id}']"
    # The original sits in its own pane, the sub-topic's messages in the list.
    assert_selector ".sub-topic-source #comment_#{@original.id}", visible: :visible
    assert_no_selector "#comments-list #comment_#{@original.id}"
    assert_selector "#comments-list #comment_#{@reply.id}"

    # The pane scrolled to the passage the sub-topic is about and highlights it.
    assert page.evaluate_script(<<~JS)
      (() => {
        const pane = document.querySelector('.sub-topic-source-body')
        const highlight = CSS.highlights.get('sub-topic-anchor')
        if (!highlight || pane.scrollTop === 0) return false
        const rect = [...highlight][0].getBoundingClientRect()
        const bounds = pane.getBoundingClientRect()
        return rect.top >= bounds.top && rect.bottom <= bounds.bottom
      })()
    JS

    page.save_screenshot(Rails.root.join("tmp/screenshots/sub_topic_stacked.png")) if ENV["SHOTS"]
    # Narrow chat (docked): the original above the messages.
    assert_no_selector ".comments-split.comments-split--wide"
    stacked = page.evaluate_script(<<~JS)
      document.querySelector('.sub-topic-source').getBoundingClientRect().bottom <=
        document.getElementById('comments-list').getBoundingClientRect().top
    JS
    assert stacked

    # Wide chat (full screen): side by side.
    find("#comments-popup .comments-popup-fullscreen").click
    assert_selector ".comments-split.comments-split--wide"
    side_by_side = page.evaluate_script(<<~JS)
      document.querySelector('.sub-topic-source').getBoundingClientRect().right <=
        document.getElementById('comments-list').getBoundingClientRect().left
    JS
    assert side_by_side
    page.save_screenshot(Rails.root.join("tmp/screenshots/sub_topic_wide.png")) if ENV["SHOTS"]

    # The breadcrumb leads back to the topic, which has no pane.
    find(".sub-topic-crumb-back").click
    assert_selector "#comments-list #comment_#{@original.id}"
    assert_selector ".sub-topic-source", visible: :hidden
    assert_selector ".sub-topic-crumb", visible: :hidden
  end

  test "the original message's link opens that message in its own topic" do
    # Enough later messages that the topic's latest page no longer holds it.
    80.times do |index|
      @creative.comments.create!(content: "Later message #{index + 1}", user: @user, topic: @main, skip_dispatch: true)
    end
    open_chat
    open_sub_topic_from_badge
    assert_selector ".sub-topic-source #comment_#{@original.id}", visible: :visible

    # The header carries the link; the message's own copy of it is not shown.
    assert_selector ".sub-topic-source-body .sub-topic-reference-source", visible: :hidden
    find(".sub-topic-source-header .sub-topic-source-link .comment-topic-switch", text: "Open in #Main").click

    assert_selector "#comments-list #comment_#{@original.id}[data-highlighted='true']"
    assert_selector ".sub-topic-source", visible: :hidden
    assert_selector ".sub-topic-crumb", visible: :hidden
    # The list followed the sub-topic's latest message; it must not go back to
    # the bottom of this one once the load settles.
    sleep 0.5
    in_view = page.evaluate_script(<<~JS)
      (() => {
        const list = document.querySelector('#comments-list').getBoundingClientRect()
        const message = document.querySelector('#comment_#{@original.id}').getBoundingClientRect()
        return message.bottom > list.top && message.top < list.bottom
      })()
    JS
    assert in_view
  end

  test "the original message folds down to its header and is sized by the divider" do
    open_chat
    open_sub_topic_from_badge
    assert_selector ".sub-topic-source #comment_#{@original.id}", visible: :visible

    # The header says who wrote it; the message keeps the room for its text.
    assert_selector ".sub-topic-source-header .sub-topic-source-meta", text: "SubTopicUser"
    assert_selector ".sub-topic-source-body .comment-byline", visible: :hidden

    height = -> { page.evaluate_script("document.querySelector('.sub-topic-source').getBoundingClientRect().height") }
    default_height = height.call
    divider = find(".sub-topic-source-resizer")
    divider.send_keys(:home)
    assert_operator height.call, :<, default_height
    smallest = height.call
    divider.send_keys(:end)
    assert_operator height.call, :>, smallest
    page.save_screenshot(Rails.root.join("tmp/screenshots/sub_topic_source_resized.png")) if ENV["SHOTS"]
    divider.double_click
    assert_in_delta default_height, height.call, 1

    find(".sub-topic-source-toggle").click
    assert_selector ".sub-topic-source.sub-topic-source--collapsed"
    assert_selector ".sub-topic-source-body", visible: :hidden
    assert_selector ".sub-topic-source-header .sub-topic-source-preview", text: PASSAGE
    assert_selector "#comments-list #comment_#{@reply.id}"
    page.save_screenshot(Rails.root.join("tmp/screenshots/sub_topic_source_collapsed.png")) if ENV["SHOTS"]

    # Folded stays folded the next time the sub-topic is opened.
    open_chat
    open_sub_topic_from_badge
    assert_selector ".sub-topic-source.sub-topic-source--collapsed"
    assert_selector ".sub-topic-source-body", visible: :hidden

    # Unfolded, it is at the passage the sub-topic is about.
    find(".sub-topic-source-toggle").click
    assert_selector ".sub-topic-source #comment_#{@original.id}", visible: :visible
    in_view = page.evaluate_script(<<~JS)
      (() => {
        const pane = document.querySelector('.sub-topic-source-body')
        const rect = [...CSS.highlights.get('sub-topic-anchor')][0].getBoundingClientRect()
        const bounds = pane.getBoundingClientRect()
        return pane.scrollTop > 0 && rect.top >= bounds.top && rect.bottom <= bounds.bottom
      })()
    JS
    assert in_view

    # Beside the messages it folds to a rail.
    find(".sub-topic-source-toggle").click
    find("#comments-popup .comments-popup-fullscreen").click
    assert_selector ".comments-split.comments-split--wide"
    rail_width = page.evaluate_script("document.querySelector('.sub-topic-source').getBoundingClientRect().width")
    assert_operator rail_width, :<, 60
    page.save_screenshot(Rails.root.join("tmp/screenshots/sub_topic_source_rail.png")) if ENV["SHOTS"]
  end

  test "starting a sub-topic from a passage opens it beside the original, with the passage quoted" do
    open_chat
    assert_selector "#comments-list #comment_#{@original.id}"

    page.execute_script(<<~JS, @original.id)
      const popup = document.getElementById('comments-popup')
      window.Stimulus.getControllerForElementAndIdentifier(popup, 'comments--topics')
        .startSubTopic(String(arguments[0]), 'Paragraph 3 of the plan.')
    JS

    assert_selector ".sub-topic-crumb .sub-topic-crumb-name", text: "Paragraph 3 of the plan."
    assert_selector ".sub-topic-source #comment_#{@original.id}", visible: :visible
    assert_selector "#comment-topics .topic-tag.active[data-id='#{@main.id}'] .topic-sub-count", text: "↳ 2"
    assert_selector "#new-comment-form .review-quotes-container", text: "Paragraph 3 of the plan."
    highlighted = page.evaluate_script("[...CSS.highlights.get('sub-topic-anchor')].map(range => range.toString()).join('')")
    assert_equal "Paragraph 3 of the plan.", highlighted
  end
end
