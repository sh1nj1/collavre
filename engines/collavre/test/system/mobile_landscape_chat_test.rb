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

  test "private lock swings left and keeps the same text color in both states" do
    toggle = find(".composer-private")
    page.execute_script(<<~JS)
      const style = document.createElement("style")
      style.textContent = "* { transition: none !important }"
      document.head.append(style)
    JS
    %w[light dark].each do |mode|
      page.execute_script("document.body.classList.remove('light-mode', 'dark-mode'); document.body.classList.add(arguments[0] + '-mode')", mode)
      color = toggle.evaluate_script("getComputedStyle(this).color")
      toggle.click
      assert_equal "rgba(0, 0, 0, 0)", toggle.evaluate_script("getComputedStyle(this).backgroundColor")
      assert_equal color, toggle.evaluate_script("getComputedStyle(this).color")
      assert_equal color, find(".private-on rect").evaluate_script("getComputedStyle(this).fill")
      pivot = find(".private-on path").evaluate_script("this.getPointAtLength(0).x")
      toggle.click
      shackle = find(".private-off path")
      assert_equal pivot, shackle.evaluate_script("this.getPointAtLength(0).x")
      assert_operator shackle.evaluate_script("this.getPointAtLength(this.getTotalLength()).x"), :<, find(".private-off rect")["x"].to_f
    end
    assert_equal "rgba(0, 0, 0, 0)", toggle.evaluate_script("getComputedStyle(this).backgroundColor")
    body = find(".private-off rect")
    assert_equal "none", body.evaluate_script("getComputedStyle(this).fill")
  end

  test "icon actions show their hover labels on tap without swallowing the action" do
    assert_selector "#new-comment-form .composer-action[title] svg", count: 4
    assert_no_selector ".composer-action-label"
    # Keep the native file picker and microphone prompt out of the test.
    page.execute_script(<<~JS)
      document.getElementById('comment-images').click = () => window.pickerOpened = true
      window.SpeechRecognition = class extends EventTarget {}
      SpeechRecognition.prototype.start = function() { this.dispatchEvent(new Event('start')) }
      SpeechRecognition.prototype.stop = function() { this.dispatchEvent(new Event('end')) }
    JS
    find("#attach-image-btn").click
    assert page.evaluate_script("window.pickerOpened")
    assert_selector '#attach-image-btn[data-hint="Image"]'
    find("#voice-comments-btn").click
    assert_selector '#voice-comments-btn.voice-input-active[data-hint="Voice"] svg'
    find("#voice-comments-btn").click
    assert_selector '#voice-comments-btn[title="Voice"] svg'
    assert_selector ".composer-private svg.private-off"
    assert_equal "none", find("#comment-private").evaluate_script("getComputedStyle(this).appearance")
    find("label.composer-action").click
    assert_checked_field "comment-private"
    assert_selector 'label[data-hint="Private"] svg.private-on'
    assert_no_selector ".composer-private svg.private-off"
    find("#comment-private").send_keys(:space)
    assert_unchecked_field "comment-private"
    assert_selector ".composer-private svg.private-off"
    assert_no_selector ".composer-private svg.private-on"
    find("#search-comments-btn").click
    assert_no_selector "label[data-hint]"
    assert_selector '#search-comments-btn[data-hint="Search"]'
    assert_equal '"Search"', page.evaluate_script("getComputedStyle(document.querySelector('#search-comments-btn'), '::after').content")
    assert_no_selector ".composer-action[data-hint]", wait: 3

    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    assert_selector ".composer-action-label", count: 4
    find("#search-comments-btn").click
    assert_no_selector ".composer-action[data-hint]"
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
    # Crossing the docking breakpoint reloads the chat, which replaces the topic
    # chip mid-drag, so start from a settled page.
    page.refresh
    assert_selector "#comments-popup.docked #comment_#{@comment.id}"
    target = find("#creative-#{@target.id}")
    assert_operator target.native.rect.x + target.native.rect.width, :<=, find("#comments-popup").native.rect.x

    find('[aria-controls="comment-topics-bar"]').click
    chip = "#comment-topics .topic-tag[data-id='#{@topic.id}']"
    drag_and_drop_with_offset(find(chip), target, 0, 0)
    assert_no_selector chip
    assert_equal @target.id, @topic.reload.creative_id
  end

  test "the regular popup fits above the keyboard and returns to its place" do
    assert_no_selector "#comments-popup.docked"
    assert_composer_fits_above_keyboard
  end

  test "the docked chat fits above the keyboard" do
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
      width: 854, height: 390, deviceScaleFactor: 1, mobile: false)
    # Crossing the docking breakpoint reloads the chat, so start from a settled page.
    page.refresh
    assert_selector "#comments-popup.docked"
    assert_composer_fits_above_keyboard
  end

  private

  def assert_composer_fits_above_keyboard
    # Deliver focus events even when the browser window is in the background.
    page.driver.browser.execute_cdp("Emulation.setFocusEmulationEnabled", enabled: true)
    assert_selector "#comments-popup #comment_#{@comment.id}"
    before = settled_popup_rect
    page.execute_script(<<~JS)
      const viewport = new EventTarget()
      Object.assign(viewport, { width: innerWidth, height: 150, offsetTop: 20, offsetLeft: 0, scale: 1 })
      Object.defineProperty(window, 'visualViewport', { configurable: true, value: viewport })
    JS
    # The composer may already have focus from opening; refocus to observe the new viewport.
    find("#new-comment-form textarea").execute_script("this.blur(); this.focus()")
    assert_selector "#comments-popup[data-keyboard-open]"

    popup = settled_popup_rect
    assert_operator popup["bottom"], :<=, 170.5
    assert_equal before.values_at("left", "width"), popup.values_at("left", "width")
    composer = page.evaluate_script("document.querySelector('#new-comment-form textarea').getBoundingClientRect().toJSON()")
    assert_operator composer["top"], :>=, 20
    assert_operator composer["bottom"], :<=, 170.5

    page.execute_script("document.activeElement.blur()")
    assert_equal before, settled_popup_rect
  end

  def settled_popup_rect
    page.evaluate_async_script(<<~JS)
      const done = arguments[0], popup = document.getElementById('comments-popup')
      requestAnimationFrame(async () => {
        await Promise.allSettled(popup.getAnimations().map(a => a.finished))
        done(popup.getBoundingClientRect().toJSON())
      })
    JS
  end

  def topmost?(selector)
    page.evaluate_script(<<~JS, find(selector))
      (function (element) {
        const { left, top, width, height } = element.getBoundingClientRect()
        return document.elementFromPoint(left + width / 2, top + height / 2) === element
      })(arguments[0])
    JS
  end
end
