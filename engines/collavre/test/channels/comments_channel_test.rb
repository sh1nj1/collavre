require "test_helper"

module Collavre
  class CommentsChannelTest < ActionCable::Channel::TestCase
    tests Collavre::CommentsChannel

    setup do
      @creative = Creative.create!(user: users(:one), description: "Chat")
      @share = CreativeShare.create!(creative: @creative, user: users(:two), permission: :read)
      stub_connection current_user: users(:two)
    end

    test "read permission cannot subscribe to chat" do
      subscribe creative_id: @creative.id
      assert subscription.rejected?
      assert_no_streams
    end

    test "read permission cannot subscribe to agent topic dispatches" do
      channel = AgentChannel.new(connection, "agent", { topic_id: agent_topic.id })
      channel.singleton_class.include(ActionCable::Channel::ChannelStub)
      channel.subscribed
      assert channel.rejected?
    end

    def agent_topic
      @creative.topics.create!(name: "Agent dispatch", user: users(:one))
    end

    # ActionCable's default test stub records stream names but drops handlers.
    # Exercise the actual delivery callback on both sides of a share change.
    [ CommentsChannel, TopicsChannel, CommentsPresenceChannel, AgentChannel ].each do |channel|
      test "#{channel.name} stops delivering chat content after downgrade" do
        @share.update!(permission: :feedback)
        params = channel == AgentChannel ? { topic_id: agent_topic.id } : { creative_id: @creative.id }
        instance = channel.new(connection, "chat", params)
        instance.singleton_class.include(ActionCable::Channel::ChannelStub)
        handler = nil
        capture = ->(_name, callback = nil, **, &block) { handler ||= callback || block }
        instance.stub(:stream_from, capture) { instance.subscribed }

        payload = { "agent_status" => { "content" => "first" } }
        handler.call(payload)
        assert_equal payload, transmissions.last
        @share.update!(permission: :read)
        assert_no_difference -> { transmissions.size } do
          handler.call({ "agent_status" => { "content" => "second" } })
        end
      end
    end
  end
end
