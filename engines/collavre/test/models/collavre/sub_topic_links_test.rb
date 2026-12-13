# frozen_string_literal: true

require "test_helper"

module Collavre
  class SubTopicLinksTest < ActiveSupport::TestCase
    include ActionCable::TestHelper

    setup do
      @user = users(:one)
      @creative = Creative.create!(description: "Plan", user: @user)
      @main = @creative.main_topic(fallback_user: @user)
      @comment = @creative.comments.create!(content: "Plan body", user: @user, topic: @main, skip_dispatch: true)
      @sub_topic = Topics::SubTopicStarter.new(creative: @creative, user: @user, comment: @comment).call.first
    end

    test "the sub-topic follows its message to another topic" do
      other = @creative.topics.create!(name: "Other", user: @user)

      assert_membership_broadcast(other.id) { @comment.update!(topic: other) }

      assert_equal other.id, @sub_topic.reload.parent_topic_id
      assert_equal @comment.id, @sub_topic.anchor_comment_id
    end

    test "the sub-topic is detached when its message moves into a sub-topic" do
      second_anchor = @creative.comments.create!(content: "Second", user: @user, topic: @main, skip_dispatch: true)
      second = Topics::SubTopicStarter.new(creative: @creative, user: @user, comment: second_anchor).call.first

      @comment.update!(topic: second)

      assert_nil @sub_topic.reload.parent_topic_id
      assert_nil @sub_topic.anchor_comment_id
    end

    test "the sub-topic is detached when its message moves to another creative" do
      other = Creative.create!(description: "Other", user: @user)

      assert_membership_broadcast(nil) do
        @comment.update!(creative: other, topic: other.main_topic(fallback_user: @user))
      end

      assert_nil @sub_topic.reload.parent_topic_id
      assert_nil @sub_topic.anchor_comment_id
    end

    test "editing the message leaves the sub-topic alone" do
      @comment.update!(content: "Edited")

      assert_equal @main.id, @sub_topic.reload.parent_topic_id
    end

    test "deleting the message or the parent keeps the discussion as an ordinary topic" do
      reply = @creative.comments.create!(content: "Reply", user: @user, topic: @sub_topic, skip_dispatch: true)

      @comment.destroy!
      assert_nil @sub_topic.reload.anchor_comment_id
      assert_equal @main.id, @sub_topic.parent_topic_id

      other = @creative.topics.create!(name: "Other", user: @user)
      @sub_topic.update!(parent_topic: other)
      other.destroy!
      assert_nil @sub_topic.reload.parent_topic_id
      assert Comment.exists?(reply.id)
    end

    test "moving a topic to another creative detaches its sub-topics and its own parent" do
      parent = @creative.topics.create!(name: "Parent", user: @user)
      anchor = @creative.comments.create!(content: "Anchor", user: @user, topic: parent, skip_dispatch: true)
      child = Topics::SubTopicStarter.new(creative: @creative, user: @user, comment: anchor).call.first
      destination = Creative.create!(description: "Destination", user: @user)

      Topics::TopicMove.new(topic: parent, target_creative: destination).call
      assert_nil child.reload.parent_topic_id
      assert_nil child.anchor_comment_id
      assert_equal @creative.id, child.creative_id

      Topics::TopicMove.new(topic: @sub_topic, target_creative: destination).call
      assert_nil @sub_topic.reload.parent_topic_id
      assert_nil @sub_topic.anchor_comment_id
      assert_equal destination.id, @sub_topic.creative_id
    end

    test "moving a topic to another creative removes the badges it leaves behind" do
      parent = @creative.topics.create!(name: "Parent", user: @user)
      anchor = @creative.comments.create!(content: "Anchor", user: @user, topic: parent, skip_dispatch: true)
      child = Topics::SubTopicStarter.new(creative: @creative, user: @user, comment: anchor).call.first
      plain = @creative.topics.create!(name: "Plain", user: @user)
      destination = Creative.create!(description: "Destination", user: @user)
      move = ->(topic) { Topics::TopicMove.new(topic: topic, target_creative: destination).call }

      assert_equal [ badge_selector(@sub_topic) ], removed_badges { move.call(@sub_topic) }
      assert_equal [ badge_selector(child) ], removed_badges { move.call(parent) }
      assert_empty removed_badges { move.call(plain) }
      assert_empty removed_badges { child.update!(name: "Renamed") }
    end

    test "deleting the message keeps the questions asked about it in its sub-topics" do
      quote = { quoted_comment: @comment, quoted_text: "Plan", review_type: :question }
      question = create_reply(**quote)
      follow_up = create_reply(quoted_comment: question, quoted_text: "Reply", review_type: :question)
      same_topic = @creative.comments.create!(content: "Why?", user: @user, topic: @main, skip_dispatch: true, **quote)

      @comment.destroy!

      assert_nil question.reload.quoted_comment_id
      assert_equal "Plan", question.quoted_text
      assert_equal question.id, follow_up.reload.quoted_comment_id
      assert_not Comment.exists?(same_topic.id)
    end

    test "public reply creation and deletion refresh the anchor count" do
      reply = nil
      assert_equal [ "1" ], badge_counts { reply = create_reply }
      assert_equal [ "0" ], badge_counts { reply.destroy! }
    end

    test "inline thread comments stay out of the anchor count" do
      reply = create_reply
      thread = lambda do
        @creative.comments.create!(content: "why?", user: @user, quoted_comment: reply, inline_anchor: "p1:0a1b2c3d",
                                   review_type: :question, skip_dispatch: true)
      end

      assert_equal [ "1" ], badge_counts { thread.call }
    end

    test "moving a reply refreshes both sub-topic counts" do
      second = Topics::SubTopicStarter.new(creative: @creative, user: @user, comment: @comment, quote: "body").call.first
      reply = create_reply

      assert_equal [ "0", "1" ], badge_counts { reply.update!(topic: second) }.sort
    end

    test "private replies do not refresh the shared count until made public" do
      reply = nil
      assert_empty badge_counts { reply = create_reply(private: true) }
      assert_equal [ "1" ], badge_counts { reply.update!(private: false) }
      assert_equal [ "0" ], badge_counts { reply.update!(private: true) }
      assert_empty badge_counts { reply.destroy! }
    end

    test "the serializer exposes the parent to the client, and the parent and anchor to tools" do
      assert_equal @main.id, Topics::Serializer.call(@sub_topic)[:parent_topic_id]
      assert_equal @main.id, Topics::Serializer.with_agent(@sub_topic, nil)[:parent_topic_id]
      tool = Topics::Serializer.for_tool(@sub_topic)
      assert_equal @main.id, tool[:parent_topic_id]
      assert_equal @comment.id, tool[:anchor_comment_id]
      assert_not Topics::Serializer.for_tool(@main).key?(:parent_topic_id)
    end

    private

    def assert_membership_broadcast(parent_id)
      stream = TopicsChannel.broadcasting_for(@creative)
      callbacks = []
      defer = ->(&callback) { callbacks << callback }

      assert_no_broadcasts(stream) do
        ActiveRecord.stub(:after_all_transactions_commit, defer) { yield }
      end
      assert_broadcast_on(stream, { action: "updated", topic: { id: @sub_topic.id, parent_topic_id: parent_id } }) do
        callbacks.each(&:call)
      end
    end

    def create_reply(**attributes)
      @creative.comments.create!(content: "Reply", user: @user, topic: @sub_topic, skip_dispatch: true, **attributes)
    end

    def badge_selector(topic)
      ".comment-sub-topic-badge[data-topic-id='#{topic.id}']"
    end

    def removed_badges(&block)
      stream = Turbo::StreamsChannel.send(:stream_name_from, [ @creative, :comments ])
      capture_broadcasts(stream, &block).filter_map do |html|
        Nokogiri::HTML.fragment(html).at_css("turbo-stream[action='remove'][targets*='.comment-sub-topic-badge']")&.[]("targets")
      end
    end

    def badge_counts(&block)
      stream = Turbo::StreamsChannel.send(:stream_name_from, [ @creative, :comments ])
      capture_broadcasts(stream, &block).filter_map do |html|
        update = Nokogiri::HTML.fragment(html).at_css("turbo-stream[action='update'][targets*='.comment-sub-topic-count'] template")
        update&.text
      end
    end
  end
end
