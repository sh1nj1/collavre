# frozen_string_literal: true

require "test_helper"

module Collavre
  module Topics
    class SubTopicStarterTest < ActiveSupport::TestCase
      include ActionCable::TestHelper

      setup do
        @user = users(:one)
        @creative = Creative.create!(description: "Plan", user: @user)
        @main = @creative.main_topic(fallback_user: @user)
        @comment = @creative.comments.create!(content: "## Plan\n1. **First** item\n2. Second item", user: @user,
                                              topic: @main, skip_dispatch: true)
      end

      test "starts a sub-topic anchored to the message and named after it" do
        topic, created = start

        assert created
        assert_equal @main, topic.parent_topic
        assert_equal @comment, topic.anchor_comment
        assert_nil topic.anchor_quote
        assert_equal "Plan 1. First item 2. Second it…", topic.name
        assert topic.sub_topic?
        assert_equal [ topic ], @comment.anchored_topics.to_a
        assert_equal [ topic ], @main.sub_topics.to_a
      end

      test "a selected passage narrows the sub-topic and names it" do
        topic, = start(quote: "  Second item ")

        assert_equal "Second item", topic.anchor_quote
        assert_equal "Second item", topic.name
      end

      test "reopens the sub-topic of the same message and passage instead of duplicating it" do
        first, = start(quote: "Second item")
        whole, = start

        assert_no_difference "Topic.count" do
          again, created = start(quote: "Second item")
          assert_not created
          assert_equal first, again

          again, created = start
          assert_not created
          assert_equal whole, again
        end
      end

      test "a name that is taken or reserved gets a counter" do
        @creative.topics.create!(name: "Second item", user: @user)
        @creative.topics.create!(name: "Second item 2", user: @user)

        assert_equal "Second item 3", start(quote: "Second item").first.name
        assert_equal "Main 2", start(quote: "Main").first.name
      end

      test "a message with no usable text falls back to the default name" do
        @comment.update_columns(content: "***")

        assert_equal I18n.t("collavre.topics.sub_topic.default_name"), start.first.name
      end

      test "announces the topic to the creative and refreshes the anchored message" do
        topic = nil
        comments_stream = Turbo::StreamsChannel.send(:stream_name_from, Collavre::CommentsChannel.broadcasting_for(@creative))
        assert_broadcasts(TopicsChannel.broadcasting_for(@creative), 1) do
          assert_broadcasts(comments_stream, 1) { topic, = start }
        end
        assert_includes broadcasts(comments_stream).last, "comment-sub-topic-badge"

        payload = broadcasts(TopicsChannel.broadcasting_for(@creative)).last
        data = JSON.parse(payload)
        assert_equal "created", data["action"]
        # No user_id: it would make every chat the creator has open select (and save) the topic.
        assert_not data.key?("user_id")
        assert_equal topic.id, data.dig("topic", "id")
        assert_equal @main.id, data.dig("topic", "parent_topic_id")
      end

      test "reopening announces nothing" do
        start

        assert_no_broadcasts(TopicsChannel.broadcasting_for(@creative)) { start }
      end

      test "cannot nest: a message inside a sub-topic does not start another" do
        sub, = start
        reply = @creative.comments.create!(content: "Reply", user: @user, topic: sub, skip_dispatch: true)

        error = assert_raises(SubTopicStarter::Error) { start(comment: reply) }
        assert_equal I18n.t("collavre.topics.sub_topic.not_startable"), error.message
      end

      test "cannot start from a message of another creative" do
        other = Creative.create!(description: "Other", user: @user)

        assert_raises(SubTopicStarter::Error) do
          SubTopicStarter.new(creative: other, user: @user, comment: @comment).call
        end
      end

      test "cannot anchor across creatives when the topic moved after the message was loaded" do
        other = Creative.create!(description: "Other", user: @user)
        foreign = other.topics.create!(name: "Foreign", user: @user)
        @comment.update_columns(topic_id: foreign.id)

        assert_raises(SubTopicStarter::Error) { start(comment: @comment.reload) }
      end

      test "cannot start from the history topic" do
        history = @creative.topics.create!(name: "History log", user: @user, system_kind: "history")
        @comment.update_columns(topic_id: history.id)

        assert_raises(SubTopicStarter::Error) { start(comment: @comment.reload) }
      end

      test "rejects an anchor loaded before its message moved" do
        other = Creative.create!(description: "Other", user: @user)
        stale_comment = Comment.find(@comment.id)
        CommentMoveService.new(creative: @creative, user: @user).call(
          comment_ids: [ @comment.id ], target_creative_id: other.id
        )

        assert_no_difference "Topic.count" do
          assert_raises(SubTopicStarter::Error) { start(comment: stale_comment) }
        end
      end

      test "cannot publish a private anchor as a shared sub-topic" do
        @comment.update_columns(private: true)

        assert_no_difference "Topic.count" do
          assert_raises(SubTopicStarter::Error) { start(quote: "Second item") }
        end
      end

      private

      def start(comment: @comment, quote: nil)
        SubTopicStarter.new(creative: @creative, user: @user, comment: comment, quote: quote).call
      end
    end
  end
end
