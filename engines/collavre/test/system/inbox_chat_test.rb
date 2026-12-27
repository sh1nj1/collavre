require_relative "../application_system_test_case"

class InboxChatTest < ApplicationSystemTestCase
  setup do
    @user = User.create!(email: "home-chat@example.com", password: SystemHelpers::PASSWORD,
                         name: "Home chat", email_verified_at: Time.current, notifications_enabled: false)
    @inbox = @user.inbox_creative
    @main = @inbox.main_topic
    @other = @inbox.topics.create!(user: @user, name: "Payment retries")
    @decision = @main.comments.create!(creative: @inbox, user: @user, content: "Existing decision", skip_dispatch: true)
    @destination = Creative.create!(user: @user, description: "Checkout policy")
    Collavre::UserCreativePreference.create!(creative: @inbox, user: @user, last_topic: @other)
    resize_window_to(1440, 900)
    sign_in_via_ui(@user)
    visit collavre.creatives_path
    assert_home
  end

  test "home shares messages and drafts with Inbox Main without overriding the menu preference" do
    composer.set("Draft in Main")
    page.refresh
    assert_home
    assert_equal "Draft in Main", composer.value
    find("#inbox-menu-btn").click
    assert_selector ".topic-tag.active[data-id='#{@other.id}']"
    find(".creative-row-end .all-items-chat").click
    assert_home
    assert_equal "Draft in Main", composer.value
    count = @inbox.topics.count
    composer.send_keys(:enter)
    assert_selector "#comments-list .comment-item", text: "Draft in Main"
    assert_equal @main.id, @inbox.comments.find_by!(content: "Draft in Main").topic_id
    assert_equal count, @inbox.topics.count
  end

  test "continue takes the draft to the matching Inbox topic and waits for send" do
    count = @inbox.comments.count
    composer.set("Payment retries again")
    assert_selector ".inbox-suggestions"
    within ".inbox-suggestions" do
      assert_text @other.name
      click_button "Continue"
    end
    assert_selector ".topic-tag.active[data-id='#{@other.id}']"
    assert_no_selector ".inbox-suggestions"
    assert_equal count, @inbox.comments.count
    assert_equal "Payment retries again", composer.value
    find("#creative-#{@destination.id}").hover.find(".comments-btn").click
    assert_selector "#comments-popup[data-creative-id='#{@destination.id}'] .topic-tag.active"
    find('[data-comments--popup-target="navBack"]').click
    assert_selector ".topic-tag.active[data-id='#{@other.id}']"
    assert_equal "Payment retries again", composer.value
    composer.send_keys(:enter)
    assert_selector "#comments-list .comment-item", text: "Payment retries again"
    assert_equal @other.id, @inbox.comments.find_by!(content: "Payment retries again").topic_id
  end

  test "review previews the audience and adds only edited text after confirmation" do
    composer.set("Checkout")
    assert_selector ".inbox-suggestions a[href='/creatives/#{@destination.id}']"
    find(".inbox-suggestions header button").click
    assert_no_selector ".inbox-suggestions"
    2.times do |index|
      find("#comment_#{@decision.id} .inbox-review").click
      within "#comment_#{@decision.id} .creative-quote-review .inbox-conclusion" do
        assert_selector "option", text: "Checkout policy", visible: :all
        find("option[value='#{@destination.id}']", visible: :all).select_option
        assert_selector ".inbox-before", text: @destination.description
        assert_text @user.name
        assert_equal "Existing decision", find("textarea").value
        find("textarea").set("Retry three times")
        click_button(index.zero? ? "Cancel" : "Add conclusion")
      end
      assert_no_selector ".inbox-conclusion"
      assert_equal "Checkout policy", @destination.reload.description if index.zero?
    end
    assert_selector "#comment_#{@decision.id} a", text: "Conclusion added"
    assert_selector "#creative-#{@destination.id}", text: "Retry three times"
    refute_includes @destination.reload.description, @decision.content
    assert_equal "Existing decision", @decision.reload.content
  end

  test "dismissing a selected chat at the root returns to Main before collapsing" do
    composer.set("Unsent at home")
    find("#creative-#{@destination.id}").hover.find(".comments-btn").click
    assert_selector "#comments-popup[data-creative-id='#{@destination.id}'] .topic-tag.active"
    find("#close-comments-btn").click
    assert_home
    assert_equal "Unsent at home", composer.value
    find("#close-comments-btn").click
    assert_selector "#comments-popup.docked-collapsed"
    find(".creative-row-end .all-items-chat").click
    assert_home
  end

  test "All items opens a recreated Main and suggests related conversations there" do
    old_id = @main.id
    @main.destroy!
    page.execute_script(<<~JS, old_id)
      const popup = document.getElementById('comments-popup')
      window.Stimulus.getControllerForElementAndIdentifier(popup, 'comments--topics').removeTopic(arguments[0])
    JS
    # The saved topic takes over until the user asks for All items again.
    assert_selector ".topic-tag.active[data-id='#{@other.id}']"
    assert_no_selector ".topic-tag[data-id='#{old_id}']"
    find(".creative-row-end .all-items-chat").click
    new_id = @inbox.reload.main_topic.id
    assert_not_equal old_id, new_id
    assert_selector "#comments-popup[data-all-items] .topic-tag.active[data-id='#{new_id}']"
    composer.set("Payment retries again")
    assert_selector ".inbox-suggestions", text: @other.name
  end

  test "mobile waits for the title bubble and reopens the same draft" do
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
      width: 390, height: 844, deviceScaleFactor: 1, mobile: true)
    visit collavre.creatives_path
    assert_no_selector "#comments-popup"
    find(".creative-row-end .all-items-chat").click
    assert_home
    item = find("#comment_#{@decision.id}")
    item.find(".comment-action-container .inbox-review").click
    within item do
      assert_selector ".creative-quote-review input[type=search]"
      click_button "Cancel"
    end
    assert_no_selector ".inbox-conclusion"
    composer.set("Mobile draft")
    # The close button is still moving during the phone's slide-in transition.
    page.evaluate_async_script(<<~JS)
      const done = arguments[0], popup = document.getElementById('comments-popup')
      requestAnimationFrame(async () => {
        await Promise.allSettled(popup.getAnimations().map(a => a.finished))
        done(true)
      })
    JS
    find("#close-comments-btn").click
    assert_no_selector "#comments-popup"
    find(".creative-row-end .all-items-chat").click
    assert_home
    assert_equal "Mobile draft", composer.value
    page.refresh
    assert_home
    assert_equal "Mobile draft", composer.value
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  private

  def assert_home
    assert_selector "#comments-popup[data-all-items][data-creative-id='#{@inbox.id}']"
    assert_selector ".topic-tag.active[data-id='#{@main.id}']"
    assert_selector "#comment_#{@decision.id}"
  end

  def composer = find("#new-comment-form textarea")
end
