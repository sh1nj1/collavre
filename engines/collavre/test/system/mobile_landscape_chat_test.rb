require_relative "../application_system_test_case"

class MobileLandscapeChatTest < ApplicationSystemTestCase
  setup do
    @user = User.create!(
      email: "mobile-landscape-chat@example.com",
      password: SystemHelpers::PASSWORD,
      name: "Landscape Chat",
      email_verified_at: Time.current,
      notifications_enabled: false,
      creative_workspace_enabled: true
    )
    @creative = Creative.create!(description: "Landscape chat creative", user: @user)
    @topic = Collavre::Topic.create!(creative: @creative, name: "Saved topic", user: @user)
    @comment = Collavre::Comment.create!(creative: @creative, topic: @topic, user: @user, content: "Move me")

    resize_window_to
    sign_in_via_ui(@user)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
      width: 750, height: 315, deviceScaleFactor: 1, mobile: false)
    visit collavre.creatives_path(id: @creative.id, topic_id: @topic.id)
  end

  teardown do
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "the topic picker for selected messages opens above the chat" do
    assert_selector "#comments-popup #comment_#{@comment.id}"
    # Reserve scrollbar space on macOS too, matching the Linux CI viewport.
    page.execute_script(<<~JS)
      const style = document.createElement('style')
      style.textContent = 'html { overflow-y: scroll; } ::-webkit-scrollbar { width: 15px; }'
      document.head.append(style)
    JS
    popup = page.evaluate_script("document.getElementById('comments-popup').getBoundingClientRect().toJSON()")
    assert_equal [ 0, page.evaluate_script("document.documentElement.clientWidth") ], popup.values_at("left", "width")

    find("#comment_#{@comment.id} .comment-select-checkbox", visible: :all).execute_script("this.click()")
    find(".selection-action-topic").click

    assert_selector "#topic-search-modal"
    assert topmost?("#topic-search-modal input"), "the chat covers the topic picker"
  end

  private

  def topmost?(selector)
    page.evaluate_script(<<~JS, find(selector))
      (function (element) {
        const { left, top, width, height } = element.getBoundingClientRect()
        return document.elementFromPoint(left + width / 2, top + height / 2) === element
      })(arguments[0])
    JS
  end
end
