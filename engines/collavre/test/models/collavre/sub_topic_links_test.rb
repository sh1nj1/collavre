# frozen_string_literal: true

require "test_helper"

module Collavre
  class SubTopicLinksTest < ActiveSupport::TestCase
    setup do
      @user = users(:one)
      @creative = Creative.create!(description: "Plan", user: @user)
      @main = @creative.main_topic(fallback_user: @user)
      @comment = @creative.comments.create!(content: "Plan body", user: @user, topic: @main, skip_dispatch: true)
      @sub_topic = Topics::SubTopicStarter.new(creative: @creative, user: @user, comment: @comment).call.first
    end

    test "the sub-topic follows its message to another topic" do
      other = @creative.topics.create!(name: "Other", user: @user)

      @comment.update!(topic: other)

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

      @comment.update!(creative: other, topic: other.main_topic(fallback_user: @user))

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

    test "the serializer exposes the parent to the client, and the parent and anchor to tools" do
      assert_equal @main.id, Topics::Serializer.call(@sub_topic)[:parent_topic_id]
      assert_equal @main.id, Topics::Serializer.with_agent(@sub_topic, nil)[:parent_topic_id]
      tool = Topics::Serializer.for_tool(@sub_topic)
      assert_equal @main.id, tool[:parent_topic_id]
      assert_equal @comment.id, tool[:anchor_comment_id]
      assert_not Topics::Serializer.for_tool(@main).key?(:parent_topic_id)
    end
  end
end
