# frozen_string_literal: true

require "test_helper"

module Collavre
  module Topics
    class TopicMoveSubTopicsTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @source = Creative.create!(description: "Source", user: @user)
        @target = Creative.create!(description: "Target", user: @user)
        @parent = @source.topics.create!(name: "Parent", user: @user)
        @anchor = comment!(@parent, "Anchor")
        @child = start_sub_topic(@anchor)
        @reply = comment!(@child, "Reply")
      end

      test "sub-topics move with their messages and stay linked to the parent" do
        pointer = CommentReadPointer.create!(user: @user, creative: @source, topic: @child, last_read_comment: @reply)
        snapshot = CommentSnapshot.create!(
          creative: @source, topic: @child, user: @user, operation: "compress",
          comments_data: [ { "id" => @reply.id, "topic_id" => @child.id, "content" => "Reply" } ]
        )
        bystander = start_sub_topic(comment!(@source.main_topic(fallback_user: @user), "Elsewhere"))

        move!

        assert_equal @target.id, @child.reload.creative_id
        assert_equal @parent.id, @child.parent_topic_id
        assert_equal @anchor.id, @child.anchor_comment_id
        [ @anchor, @reply, pointer, snapshot ].each { |row| assert_equal @target.id, row.reload.creative_id }
        assert_equal @source.id, bystander.reload.creative_id
      end

      test "archived sub-topics move too and stay archived" do
        @child.archive!

        broadcasts = capture_topic_events { move!(effects: true) }

        assert_equal @target.id, @child.reload.creative_id
        assert_equal @parent.id, @child.parent_topic_id
        assert @child.archived?
        assert_equal [ [ "created", @parent.id ], [ "archived", @child.id ] ], arrivals(broadcasts)
      end

      test "announces every topic of the family on both creatives" do
        broadcasts = capture_topic_events { move!(effects: true) }

        departures = broadcasts.select { |creative_id, _| creative_id == @source.id }.map(&:last)
        assert_equal [ [ "deleted", @child.id ], [ "deleted", @parent.id ] ],
                     departures.map { |payload| payload.values_at(:action, :topic_id) }
        assert_equal [ [ "created", @parent.id ], [ "created", @child.id ] ], arrivals(broadcasts)
        assert_equal @parent.id, broadcasts.last.last.dig(:topic, :parent_topic_id)
        assert_equal 0, @source.reload.comments_count
        assert_equal 2, @target.reload.comments_count
      end

      test "a sub-topic deleted before the effects run is only removed from the source" do
        run_after_commit = lambda do |&callback|
          @child.reload.destroy!
          callback.call
        end
        broadcasts = capture_topic_events do
          ActiveRecord.stub(:after_all_transactions_commit, run_after_commit) { move!(effects: true) }
        end

        assert_includes broadcasts, [ @source.id, { action: "deleted", topic_id: @child.id } ]
        assert_equal [ [ "created", @parent.id ] ], arrivals(broadcasts)
      end

      test "a sub-topic whose name is taken at the destination is renamed" do
        second = start_sub_topic(comment!(@parent, "Anchor"))
        assert_equal [ "Anchor", "Anchor 2" ], [ @child.name, second.name ]
        @target.topics.create!(name: "Anchor", user: @user)

        move!

        assert_equal "Anchor 3", @child.reload.name
        assert_equal "Anchor 2", second.reload.name
      end

      test "a sub-topic does not take a name reserved at the destination" do
        @child.update!(name: Creative::SYSTEM_TOPIC_NAME)
        inbox = Creative.inbox_for(@user)
        inbox.topics.where(name: Creative::SYSTEM_TOPIC_NAME).destroy_all

        TopicMove.new(topic: @parent, target_creative: inbox).call

        assert_equal "#{Creative::SYSTEM_TOPIC_NAME} 2", @child.reload.name
      end

      %w[en ko].each do |locale|
        test "a blocked sub-topic keeps the whole family in place and is named in #{locale}" do
          Task.create!(name: "Queued", agent: @user, creative: @source, topic_id: @child.id, status: :queued)

          I18n.with_locale(locale) do
            error = assert_raises(TopicMove::ActiveTaskError) { move! }
            assert_equal I18n.t("collavre.topics.move.sub_topic_blocked",
              name: @child.name, reason: I18n.t("collavre.topics.move.active_tasks")), error.message
            assert_includes error.message, @child.name
          end
          [ @parent, @child, @anchor, @reply ].each { |row| assert_equal @source.id, row.reload.creative_id }
        end
      end

      test "clears the source selection of a moved sub-topic" do
        preference = UserCreativePreference.create!(user: @user, creative: @source, last_topic: @child)

        move!

        assert_nil preference.reload.last_topic_id
      end

      test "abandons outstanding logins of a moved sub-topic" do
        task = Task.create!(name: "Login", agent: @user, creative: @source, topic_id: @child.id, status: :done,
                            trigger_event_payload: { "engine_login" => { "retryable" => true } })

        move!

        assert task.reload.trigger_event_payload.dig("engine_login", "replay_abandoned")
      end

      test "reports each agent released from the family once" do
        first = pinned_agent!("first", @parent, @child)
        second = pinned_agent!("second", start_sub_topic(comment!(@parent, "Other")))

        releases = move!

        assert_equal [ [ first, :no_creative_access ], [ second, :no_creative_access ] ], releases
        assert_nil @parent.reload.primary_agent_id
        assert_nil @child.reload.primary_agent_id
      end

      private

      def move!(effects: false)
        callback = TopicMoveEffects.new(@parent, @source, @target).method(:call) if effects
        TopicMove.new(topic: @parent, target_creative: @target).call(after_commit: callback)
      end

      def comment!(topic, content)
        topic.creative.comments.create!(content: content, user: @user, topic: topic, skip_dispatch: true)
      end

      def start_sub_topic(comment)
        SubTopicStarter.new(creative: @source, user: @user, comment: comment).call.first
      end

      def pinned_agent!(name, *topics)
        agent = User.create!(name: name, email: "#{name}-#{SecureRandom.hex(4)}@example.com",
                             password: "password123", llm_vendor: "openai", llm_model: "gpt-4o")
        topics.each { |topic| topic.set_primary_agent!(agent) }
        agent
      end

      def capture_topic_events(&block)
        [].tap do |events|
          TopicsChannel.stub(:broadcast_to, ->(creative, payload) { events << [ creative.id, payload ] }, &block)
        end
      end

      def arrivals(broadcasts)
        broadcasts.select { |creative_id, _| creative_id == @target.id }
                  .map { |_, payload| [ payload[:action], payload.dig(:topic, :id) ] }
      end
    end
  end
end
