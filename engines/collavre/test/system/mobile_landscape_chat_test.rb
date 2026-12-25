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
    @target = Creative.create!(description: "Drop here", user: @user, parent: @creative)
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
    assert_selector "#comments-popup .comments-popup-fullscreen"
    assert_operator find("#comments-popup").native.rect.width, :<, 750

    find("#comment_#{@comment.id} .comment-select-checkbox", visible: :all).execute_script("this.click()")
    find(".selection-action-topic").click

    assert_selector "#topic-search-modal"
    assert topmost?("#topic-search-modal input"), "the chat covers the topic picker"
  end

  test "wide landscape keeps workspace chat docked beside the creative" do
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
      width: 854, height: 390, deviceScaleFactor: 1, mobile: false)
    assert_selector "#comments-popup.docked #comment_#{@comment.id}"
    target = find("#creative-#{@target.id}")
    assert_operator target.native.rect.x + target.native.rect.width, :<=, find("#comments-popup").native.rect.x

    find('[aria-controls="comment-topics-bar"]').click
    chip = "#comment-topics .topic-tag[data-id='#{@topic.id}']"
    drag_and_drop_with_offset(find(chip), target, 0, 0)
    assert_no_selector chip
    assert_equal @target.id, @topic.reload.creative_id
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
