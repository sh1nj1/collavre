# frozen_string_literal: true

require "test_helper"

module Collavre
  module Topics
    class SerializerTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @creative = Collavre::Creative.create!(description: "Serialize Host", user: @user)
        @topic = @creative.topics.create!(name: "Work", user: @user)
        @agent = Collavre::User.create!(name: "Pinned", email: "pin-#{SecureRandom.hex(4)}@test.test",
                                        password: "password123", llm_vendor: "google")
      end

      test "attention feeds use their localized name and reject writes" do
        topic = Creative.inbox_for(@user).attention_topic
        label = I18n.t("collavre.inbox_attention.title")
        assert_equal label, Serializer.call(topic)[:display_name]
        assert_equal label, Serializer.with_agent(topic, nil)[:display_name]
        assert_equal label, Serializer.for_tool(topic)[:name]
        assert Serializer.for_tool(topic)[:read_only]
        assert_equal I18n.t("collavre.inbox_attention.read_only"), topic.read_only_message
      end

      test "the loop is in the payload only when the caller looked it up" do
        assert_not Serializer.call(@topic).key?(:loop)
        assert_nil Serializer.call(@topic, loop_run: nil)[:loop]

        run = Collavre::LoopRun.create!(topic: @topic, creative: @creative, config: { "source" => "rule", "state" => "awaiting_user" })
        assert_equal({ "state" => "awaiting_user", "source" => "rule" }, Serializer.call(@topic, loop_run: run)[:loop].to_h)
      end

      test "a finished or archived loop shows no marker" do
        run = Collavre::LoopRun.create!(topic: @topic, creative: @creative, config: { "source" => "keep", "state" => "running" })
        assert_equal({ state: "running", source: "keep" }, Serializer.loop_json(run))

        run.update!(config: { "source" => "keep", "state" => "max_reached" })
        assert_nil Serializer.loop_json(run)
        run.update!(config: { "source" => "keep", "state" => "running" })
        run.archive!
        assert_nil Serializer.loop_json(run)
        assert_nil Serializer.loop_json(nil)
      end

      test "the broadcast payload carries the pin, the lock flag and the unread count" do
        @topic.set_primary_agent!(@agent)
        data = Serializer.call(@topic, unread_count: 3)

        assert_equal @topic.id, data[:id]
        assert_equal "Pinned", data[:primary_agent][:name]
        assert_equal false, data[:agent_locked]
        assert_equal 3, data[:unread_count]
      end

      # The controller built this payload through view_context, which carries the
      # request; Serializer reaches the same helper through ApplicationController
      # .helpers, which does not. user_avatar_url falls through to
      # main_app.url_for(variant) for an attached avatar, and url_for outside a
      # request needs a host — so an agent with an uploaded avatar is the case
      # where the two paths could diverge or raise.
      test "an agent with an attached avatar serializes without a request context" do
        @agent.avatar.attach(
          io: StringIO.new(file_fixture("small.png").binread),
          filename: "avatar.png",
          content_type: "image/png"
        )
        @topic.set_primary_agent!(@agent)

        data = Serializer.call(@topic)

        assert data[:primary_agent][:avatar_url].present?
        assert_equal false, data[:primary_agent][:default_avatar]
      end

      # Serializer resolves the avatar itself instead of calling user_json, so
      # pin the two payloads together for the case where user_json still works
      # (no attached avatar, hence no main_app.url_for). Guards the keys the
      # client merges from drifting apart. Compared with string keys because
      # topic.slice returns a HashWithIndifferentAccess, which stringifies the
      # nested hash on assignment — true of the controller code this replaced
      # too, and invisible once the payload is JSON.
      test "the agent payload matches user_json wherever user_json can run" do
        @topic.set_primary_agent!(@agent)

        assert_equal ::ApplicationController.helpers.user_json(@agent).deep_stringify_keys,
          Serializer.call(@topic)[:primary_agent].deep_stringify_keys
      end

      test "capability-invalidated pins are cleared in ordinary topic payloads only" do
        @topic.set_primary_agent!(@agent)
        session = @creative.topics.create!(name: "Session", user: @user,
                                          primary_agent: @agent, session_id: "serializer-session")
        capabilities = AiClient.vendor_capabilities.deep_dup

        AiClient.stub :vendor_capabilities, capabilities do
          AiClient.register_vendor_capabilities("google", capabilities: [ :judge ])

          assert_nil Serializer.call(@topic.reload)[:primary_agent]
          assert Serializer.call(@topic).key?(:primary_agent)
          assert_nil Serializer.with_agent(@topic, @agent)[:primary_agent]
          assert_not Serializer.for_tool(@topic).key?(:primary_agent)
          assert_equal @agent.id, Serializer.call(session)[:primary_agent][:id]
          assert_equal @agent.id, Serializer.with_agent(session, @agent)[:primary_agent][:id]
          assert_equal @agent.id, Serializer.for_tool(session)[:primary_agent][:id]
          assert_equal @agent.id, @topic.reload.primary_agent_id
        end

        assert_equal @agent.id, Serializer.call(@topic)[:primary_agent][:id]
      end

      test "unread_count and archived_at are omitted when absent" do
        data = Serializer.call(@topic)

        assert_not data.key?(:unread_count)
        assert_not data.key?(:archived_at)
        assert_not data.key?(:primary_agent)
      end

      test "archived_at is included once the topic is archived" do
        @topic.archive!

        assert_not_nil Serializer.call(@topic)[:archived_at]
      end

      test "with_agent always carries primary_agent, explicitly nil when cleared" do
        data = Serializer.with_agent(@topic, nil)

        assert data.key?(:primary_agent)
        assert_nil data[:primary_agent]
      end

      test "the tool payload names the agent and flags main topics" do
        main = @creative.main_topic(fallback_user: @user)
        @topic.set_primary_agent!(@agent)

        assert Serializer.for_tool(main)[:main]
        assert_equal({ id: @agent.id, name: "Pinned" }, Serializer.for_tool(@topic)[:primary_agent])
      end

      test "History payloads expose the localized display contract instead of an internal collision name" do
        @creative.topics.create!(name: Creative::HISTORY_TOPIC_NAME, user: @user)
        history = @creative.history_topic

        assert_equal Creative::HISTORY_TOPIC_INTERNAL_NAME, history.name
        assert Serializer.call(history)[:read_only]
        assert_equal I18n.t("collavre.topics.history_name"), Serializer.call(history)[:display_name]
        assert Serializer.with_agent(history, nil)[:read_only]
        assert_equal Creative::HISTORY_TOPIC_NAME, Serializer.for_tool(history)[:name]
        assert Serializer.for_tool(history)[:read_only]
      end

      test "the tool payload flags System only on an inbox creative" do
        ordinary_system = @creative.topics.create!(name: Creative::SYSTEM_TOPIC_NAME, user: @user)
        inbox = Creative.create!(description: "Inbox", user: @user, data: { "kind" => "inbox" })

        assert_not Serializer.for_tool(ordinary_system)[:system]
        assert Serializer.for_tool(inbox.system_topic)[:system]
      end

      test "a sub-topic carries the message and passage it hangs off, and its message count when counted" do
        comment = @creative.comments.create!(content: "Plan body", user: @user, topic: @topic, skip_dispatch: true)
        sub_topic = @creative.topics.create!(name: "Body", user: @user, parent_topic: @topic, anchor_comment: comment,
                                             anchor_quote: "body")

        data = Serializer.call(sub_topic)
        assert_equal @topic.id, data[:parent_topic_id]
        assert_equal comment.id, data[:anchor_comment_id]
        assert_equal "body", data[:anchor_quote]
        assert_not data.key?(:message_count)
        assert_equal 3, Serializer.call(sub_topic, message_count: 3)[:message_count]

        ordinary = Serializer.call(@topic, message_count: 3)
        assert_not ordinary.key?(:anchor_quote)
        assert_not ordinary.key?(:message_count)
      end

      test "sub-topic message counts cover every sub-topic and nothing else" do
        comment = @creative.comments.create!(content: "Plan body", user: @user, topic: @topic, skip_dispatch: true)
        busy = @creative.topics.create!(name: "Busy", user: @user, parent_topic: @topic, anchor_comment: comment)
        quiet = @creative.topics.create!(name: "Quiet", user: @user, parent_topic: @topic, anchor_comment: comment)
        2.times { @creative.comments.create!(content: "Reply", user: @user, topic: busy, skip_dispatch: true) }
        @creative.comments.create!(content: "Private", user: @user, topic: busy, private: true, skip_dispatch: true)

        assert_equal({ busy.id => 2, quiet.id => 0 }, Serializer.sub_topic_message_counts([ @topic, busy, quiet ]))
        assert_empty Serializer.sub_topic_message_counts([ @topic ])
      end

      test "the tool payload drops absent stats instead of reporting them as zero" do
        data = Serializer.for_tool(@topic)

        assert_not data.key?(:message_count)
        assert_equal false, data[:archived]
      end

      test "the tool payload reports stats when they are supplied" do
        data = Serializer.for_tool(@topic, message_count: 4, message_chars: 90, last_message_at: Time.current)

        assert_equal 4, data[:message_count]
        assert_equal 90, data[:message_chars]
        assert_match(/\A\d{4}-/, data[:last_message_at])
      end
    end
  end
end
