require_relative "../application_system_test_case"

class CommentResumePositionTest < ApplicationSystemTestCase
  setup do
    @user = User.create!(
      email: "resume-position@example.com",
      password: SystemHelpers::PASSWORD,
      name: "Resume Position",
      email_verified_at: Time.current,
      notifications_enabled: false,
      creative_workspace_enabled: true,
      system_admin: true
    )
    @creative = Creative.create!(description: "Chat history", user: @user)
    @topic = @creative.main_topic(fallback_user: @user)
    @messages = Array.new(80) { |index| create_message("Message #{index}") }

    resize_window_to(1440, 900)
    sign_in_via_ui(@user)
    visit collavre.creatives_path(id: @creative.id, open_comments: true)
    assert_selector "#comment_#{@messages.last.id}", wait: 10
  end

  test "returning to the window keeps the message being read in place" do
    target = @messages[30]
    load_history_until(target)
    before = place_at_top(target)

    return_to_window

    assert_in_delta before, offset_of(target), 2
    # The reload is a window around the reader, so newer pages still follow.
    assert_no_selector "#comment_#{@messages.last.id}"
    page.document.synchronize(10) do
      page.execute_script("const l = document.querySelector('#comments-list'); l.scrollTop = l.scrollHeight")
      raise Capybara::ElementNotFound unless page.has_selector?("#comment_#{@messages.last.id}", wait: 0.2)
    end
  end

  test "scrolling past the reloaded page while it loads keeps the new position" do
    [ [ 25, 65 ], [ 65, 25 ] ].each do |from, to|
      load_history_until(@messages[5])
      place_at_top(@messages[to])
      expected = offset_of(@messages[to])
      place_at_top(@messages[from])

      return_to_window(scroll_to: @messages[to])

      assert_in_delta expected, offset_of(@messages[to]), 2
      visit collavre.creatives_path(id: @creative.id, open_comments: true)
      assert_selector "#comment_#{@messages.last.id}", wait: 10
    end
  end

  test "returning to the window at the latest message follows new messages" do
    page.document.synchronize(10) { raise Capybara::ElementNotFound unless distance_to_bottom <= 1 }
    latest = Comment.insert!({ creative_id: @creative.id, topic_id: @topic.id, user_id: @user.id,
      content: "Arrived while away", topic_assigned_at: Time.current, created_at: Time.current, updated_at: Time.current }, returning: :id).first["id"]

    return_to_window

    assert_selector "#comment_#{latest}", wait: 10
    page.document.synchronize(10) { raise Capybara::ElementNotFound unless distance_to_bottom <= 1 }
  end

  private

  def create_message(content)
    Comment.create!(creative: @creative, topic: @topic, user: @user, content: content)
  end

  def load_history_until(message)
    page.document.synchronize(15) do
      page.execute_script("const l = document.querySelector('#comments-list'); l.scrollTop = 1; l.scrollTop = 0")
      raise Capybara::ElementNotFound unless page.has_selector?("#comment_#{message.id}", wait: 0.3)
    end
  end

  def place_at_top(message)
    page.execute_script(<<~JS, message.id)
      const list = document.querySelector('#comments-list')
      const item = document.getElementById(`comment_${arguments[0]}`)
      list.scrollTop += item.getBoundingClientRect().top - list.getBoundingClientRect().top + 10
    JS
    sleep 0.5
    offset_of(message)
  end

  # Fires the same events the browser sends and waits for the reload to finish.
  # scroll_to moves the reader right after the request is sent. Polled from Ruby:
  # Capybara caps an async script at default_max_wait_time, which the resume
  # dedupe window and two requests can exceed on a slow runner.
  def return_to_window(scroll_to: nil)
    page.execute_script(<<~JS, scroll_to&.id)
      const scrollTo = arguments[0]
      window.__chatReloaded = false
      document.querySelector('#comments-popup')
        .addEventListener('comments--list:loaded', () => { window.__chatReloaded = true }, { once: true })
      setTimeout(() => {
        window.dispatchEvent(new Event('focus'))
        document.dispatchEvent(new Event('visibilitychange'))
        if (!scrollTo) return
        const list = document.querySelector('#comments-list')
        const item = document.getElementById(`comment_${scrollTo}`)
        list.scrollTop += item.getBoundingClientRect().top - list.getBoundingClientRect().top + 10
      }, 1100)
    JS
    page.document.synchronize(15) do
      raise Capybara::ElementNotFound, "chat did not reload" unless page.evaluate_script("window.__chatReloaded")
    end
    sleep 0.5
  end

  def offset_of(message)
    page.evaluate_script(<<~JS)
      (() => {
        const item = document.getElementById('comment_#{message.id}')
        const list = document.querySelector('#comments-list')
        return item ? item.getBoundingClientRect().top - list.getBoundingClientRect().top : -99999
      })()
    JS
  end

  def distance_to_bottom
    page.evaluate_script("(() => { const l = document.querySelector('#comments-list'); return l.scrollHeight - l.clientHeight - l.scrollTop })()")
  end
end
