require_relative "../application_system_test_case"

# The same user with the chat of one creative open in two windows. Each
# window saves the topic it switches to half a second after the click and the
# other window follows that save, so a save from one window can arrive in the
# other after a newer click made there.
class TopicSwitchSiblingSessionTest < ApplicationSystemTestCase
  setup do
    @user = User.create!(
      email: "topic-switch-sibling@example.com",
      password: SystemHelpers::PASSWORD,
      name: "TopicSwitchUser",
      email_verified_at: Time.current,
      notifications_enabled: false
    )
    @creative = Creative.create!(description: "Plan", user: @user)
    @main = @creative.main_topic(fallback_user: @user)
    @alpha = @creative.topics.create!(name: "Alpha", user: @user)
    @beta = @creative.topics.create!(name: "Beta", user: @user)
    [ @main, @alpha, @beta ].each do |topic|
      @creative.comments.create!(content: "#{topic.name} message", user: @user, topic: topic, skip_dispatch: true)
    end
  end

  def open_chat
    resize_window_to(1400, 900)
    sign_in_via_ui(@user)
    visit collavre.creatives_path(id: @creative.id, open_comments: true)
    assert_docked_comments_loaded
    assert_selector active_chip(@main)
  end

  def chip(topic)
    "#comment-topics .topic-tag[data-id='#{topic.id}']"
  end

  def active_chip(topic)
    "#{chip(topic)}.active"
  end

  test "a save from another window does not take back a newer topic switch" do
    open_chat
    using_session(:sibling) { open_chat }

    # Settle both windows on Beta, so the switches below start from a saved topic.
    find(chip(@beta)).click
    using_session(:sibling) { assert_selector active_chip(@beta) }

    # The sibling switches to Alpha; before that save is sent, this window
    # switches to Main. Each window sends its save half a second after its
    # click, and the server keeps the save it is asked for last. Clicked back
    # to back the two saves leave some 50ms apart, close enough for a loaded
    # server to take them in the opposite order and keep Alpha. Clicking
    # midway through the sibling's half second keeps its save still unsent
    # and puts this window's save clearly after it.
    using_session(:sibling) { find(chip(@alpha)).click }
    sleep 0.25
    find(chip(@main)).click
    assert_selector active_chip(@main)

    # The sibling's save of Alpha has landed by now. This window stays on the
    # topic that was clicked last, and that is the one both end up on.
    using_session(:sibling) { assert_selector active_chip(@main) }
    assert_selector active_chip(@main)
    assert_selector "#comments-list[data-current-topic-id='#{@main.id}']"
    assert_equal @main.id, Collavre::UserCreativePreference.find_by(user: @user, creative: @creative).last_topic_id
  end
end
