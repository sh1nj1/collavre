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
    home = find(".creative-row-end .all-items-chat")
    bubble = find("#creative-#{@inbox.id} .creative-row-end .comments-btn")
    assert_in_delta bubble.evaluate_script("this.getBoundingClientRect().right"), home.evaluate_script("this.getBoundingClientRect().right"), 1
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
    click_button "Start in Inbox"
    assert_selector "#comments-list .comment-item", text: "Draft in Main"
    refute_equal @main.id, @inbox.comments.find_by!(content: "Draft in Main").topic_id
    assert_equal count + 1, @inbox.topics.count
  end

  test "cancel keeps the draft and choosing a suggested topic sends exactly once" do
    composer.set("Payment retries again")
    composer.send_keys(:enter)
    within "dialog.inbox-route:not(.inbox-route-loading)" do
      click_button "Cancel"
    end
    assert_equal "Payment retries again", composer.value
    composer.send_keys(:enter)
    within "dialog.inbox-route:not(.inbox-route-loading)" do
      find("button", text: "Payment retries").click
    end
    assert_selector ".topic-tag.active[data-id='#{@other.id}']"
    assert_selector "#comments-list .comment-item", text: "Payment retries again"
    assert_equal [ @other.id ], @inbox.comments.where(content: "Payment retries again").pluck(:topic_id)
    click_button "Organize or end conversation"
    within "dialog.inbox-route:not(.inbox-route-loading)" do
      fill_in "Category", with: "Payments"
      click_button "Save to temporary conversations"
    end
    assert_selector ".topic-tag.active[data-id='#{@main.id}']"
    assert_equal "Payments", @other.reload.creative.description
  end

  test "confirm the audience before starting in another creative" do
    composer.set("Checkout refunds")
    composer.send_keys(:enter)
    within "dialog.inbox-route:not(.inbox-route-loading)" do
      fill_in "Topic name", with: "Refund policy"
      dismiss_confirm(/Home chat/) { find("button", text: "Checkout policy").click }
      assert_empty @destination.comments
      accept_confirm(/Home chat/) { find("button", text: "Checkout policy").click }
    end
    assert_selector "#comments-popup[data-creative-id='#{@destination.id}'] .comment-item", text: "Checkout refunds"
    assert_equal "Refund policy", @destination.comments.find_by!(content: "Checkout refunds").topic.name
    assert_empty @inbox.comments.where(content: "Checkout refunds")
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
        assert_no_selector "select"
        destination = find("#inbox-destination")
        row = "#inbox-results .link-result-item[data-id='#{@destination.id}']"
        assert_selector row, text: "Checkout policy"
        if index.zero?
          find(row).click
          assert_selector ".inbox-before"
          destination.set("Missing destination")
          assert_no_selector ".inbox-before"
          assert_button "Add conclusion", disabled: true
          assert_selector "#inbox-results .link-popup-message", text: I18n.t("collavre.inbox_chat.none")
        end
        destination.set("Checkout")
        assert_selector row
        destination.send_keys(:return)
        assert_no_selector "#inbox-results"
        assert_selector ".inbox-before", text: @destination.description
        assert_text @user.name
        assert_equal "Existing decision", find("textarea").value
        find("textarea").set("Retry three times")
        within ".approval-decisions" do
          click_button(index.zero? ? "Cancel" : "Add conclusion")
        end
      end
      assert_no_selector ".inbox-conclusion"
      assert_equal "Checkout policy", @destination.reload.description if index.zero?
    end
    assert_selector "#comment_#{@decision.id} a", text: "Conclusion added"
    assert_selector "#creative-#{@destination.id}", text: "Retry three times"
    refute_includes @destination.reload.description, @decision.content
    assert_equal "Existing decision", @decision.reload.content
  end

  test "a background refresh keeps the inline review on the same message" do
    source = "#comment_#{@decision.id}"
    find("#{source} .inbox-review").click
    row = "#inbox-results .link-result-item[data-id='#{@destination.id}']"
    assert_selector row
    refresh_messages
    find(row).click
    assert_selector ".inbox-before"
    find(".inbox-conclusion textarea").set("Edited during review")
    refresh_messages
    within source do
      assert_selector ".inbox-before", text: "Checkout policy"
      assert_equal "Edited during review", find(".inbox-conclusion textarea").value
      click_button "Add conclusion"
      assert_selector "a", text: "Conclusion added"
    end
    assert_includes @destination.reload.description, "Edited during review"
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
      width: 320, height: 844, deviceScaleFactor: 1, mobile: true)
    visit collavre.creatives_path
    assert_no_selector "#comments-popup"
    find(".creative-row-end .all-items-chat").click
    assert_home
    # Wait for the mobile slide-in before clicking any controls inside the popup.
    page.evaluate_async_script(<<~JS)
      const done = arguments[0], popup = document.getElementById('comments-popup')
      requestAnimationFrame(async () => {
        await Promise.allSettled(popup.getAnimations().map(a => a.finished))
        done(true)
      })
    JS
    item = find("#comment_#{@decision.id}")
    item.find(".comment-action-container .inbox-review").click
    within item do
      destination = find("#inbox-results .link-result-item[data-id='#{@destination.id}']")
      wait_for_list_bottom
      destination.click
      assert_selector ".inbox-before", text: "Checkout policy"
      assert_no_selector "#inbox-results"
      wait_for_list_bottom
      cancel = find_button("Cancel")
      # Read both edges in one call so a scroll cannot land between them.
      gap = cancel.evaluate_script(<<~JS)
        this.closest(".comment-item").querySelector(".comment-action-container").getBoundingClientRect().top -
          this.getBoundingClientRect().bottom
      JS
      assert_operator gap, :>=, 0
      cancel.click
    end
    assert_no_selector ".inbox-conclusion"
    composer.set("Mobile draft")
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

  # The list follows its newest message a moment after the inline card grows.
  # Clicking or measuring before that scroll lands on the wrong coordinates.
  def wait_for_list_bottom
    page.document.synchronize do
      at_bottom = page.evaluate_script(<<~JS)
        (list => list.scrollHeight - list.clientHeight - list.scrollTop <= 1)(document.getElementById("comments-list"))
      JS
      raise Capybara::ExpectationNotMet, "the chat did not scroll to its newest message" unless at_bottom
    end
  end

  def refresh_messages
    page.evaluate_async_script(<<~JS)
      const done = arguments[0], popup = document.getElementById("comments-popup")
      const list = window.Stimulus.getControllerForElementAndIdentifier(popup, "comments--list")
      list.loadInitialComments({ keepPosition: true }).then(done)
    JS
  end

  def assert_home
    assert_selector "#comments-popup[data-all-items][data-creative-id='#{@inbox.id}']"
    assert_selector ".topic-tag.active[data-id='#{@main.id}']"
    assert_selector "#comment_#{@decision.id}"
  end

  def composer = find("#new-comment-form textarea")
end
