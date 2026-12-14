# frozen_string_literal: true

require "test_helper"

module Collavre
  class ChannelInjectionTest < ActiveSupport::TestCase
    setup do
      @user = users(:one)
      Collavre::Current.user = @user

      @creative = Creative.create!(description: "Test Creative", user: @user)
      @topic = Topic.create!(name: "Channel Topic", creative: @creative, user: @user)
      @channel = Channel.create!(topic: @topic, type: "Collavre::Channel")
      @bot = User.find_by!(email: "channel@collavre.local")
      @msg = Channel::InjectedMessage.new(
        speaker: @bot,
        message: "hello from PR",
        label: "PR #42",
        link: "https://github.com/owner/repo/pull/42"
      )
    end

    test "inject_into_topic! creates a comment authored by the speaker" do
      assert_difference -> { Comment.where(creative_id: @creative.id).count }, 1 do
        @channel.inject_into_topic!(@msg)
      end
      comment = Comment.where(creative_id: @creative.id).last
      assert_equal "hello from PR", comment.content
      assert_equal "channel@collavre.local", comment.user.email
      assert_equal @topic.id, comment.topic_id
      assert_equal @creative.id, comment.creative_id
    end

    test "inject_into_topic! caches label and link on channel" do
      @channel.inject_into_topic!(@msg)
      @channel.reload
      assert_equal "PR #42", @channel.latest_label
      assert_equal "https://github.com/owner/repo/pull/42", @channel.latest_link
      assert_not_nil @channel.last_event_at
    end

    test "inject_into_topic! dispatches the comment as one routing must not leave unanswered" do
      payloads = dispatched_payloads { @channel.inject_into_topic!(@msg) }

      assert_equal [ true ], payloads.map { |payload| payload.dig(:comment, :always_route) }
    end

    test "inject_into_topic! leaves a confirmation notice to ordinary routing" do
      payloads = dispatched_payloads { @channel.inject_into_topic!(@msg, always_route: false) }

      assert_equal [ false ], payloads.map { |payload| payload[:comment].key?(:always_route) }
    end

    test "inject_into_topic! leaves an agent's own relayed comment to ordinary routing" do
      agent = User.create!(email: "relay-agent@example.com", name: "Relay Agent", password: TEST_PASSWORD,
                           llm_vendor: "openai", llm_model: "gpt-4o-mini")
      comment = @channel.inject_into_topic!(@msg.with(speaker: agent), skip_dispatch: true)

      assert agent.ai_user?
      assert_not comment.always_route
      assert_not comment.dispatch_payload[:comment].key?(:always_route)
    end

    test "inject_into_topic! always routes a comment relayed under a person's name" do
      payloads = dispatched_payloads { @channel.inject_into_topic!(@msg.with(speaker: @user)) }

      assert_equal [ true ], payloads.map { |payload| payload.dig(:comment, :always_route) }
    end

    test "an ordinary comment is not marked for forced routing" do
      comment = Comment.create!(creative: @creative, topic: @topic, user: @user, content: "hi", skip_dispatch: true)

      assert_not comment.dispatch_payload[:comment].key?(:always_route)
    end

    private

    def dispatched_payloads
      payloads = []
      capture = ->(_event, payload, **) { payloads << payload and [] }
      SystemEvents::Dispatcher.stub(:dispatch, capture) { yield }
      payloads
    end
  end
end
