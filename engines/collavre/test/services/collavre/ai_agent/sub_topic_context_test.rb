# frozen_string_literal: true

require "test_helper"

module Collavre
  module AiAgent
    class SubTopicContextTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @creative = Creative.create!(description: "Plan", user: @user)
        @main = @creative.main_topic(fallback_user: @user)
        @anchor = @creative.comments.create!(content: "1. First\n2. Second", user: @user, topic: @main,
                                             skip_dispatch: true)
      end

      test "a turn in a sub-topic is told which message and passage it is about" do
        text = SubTopicContext.prepend_to("Why second?", reply_in(sub_topic(quote: "Second")))

        assert_includes text, I18n.t("collavre.ai_agent.sub_topic.intro", author: @user.display_name, parent: @main.name)
        assert_includes text, "«Second»"
        assert_includes text, "1. First\n2. Second"
        assert text.end_with?("\n\nWhy second?")
      end

      test "blocked anchors and selections do not enter the prompt" do
        reply = reply_in(sub_topic(quote: "Second"))
        @anchor.update!(routing_block_reason: "")
        assert_equal "Why?", SubTopicContext.prepend_to("Why?", reply)
      end

      test "without a selected passage only the message is given" do
        text = SubTopicContext.prepend_to("Thoughts?", reply_in(sub_topic))

        assert_not_includes text, "«"
        assert_includes text, "1. First\n2. Second"
      end

      test "a system-authored anchor is attributed to the system user" do
        @anchor.update_columns(user_id: nil)

        text = SubTopicContext.prepend_to("Thoughts?", reply_in(sub_topic))

        assert_includes text, I18n.t("collavre.comments.system_user")
      end

      test "text is left alone outside a sub-topic, without a comment, or once the anchor is gone" do
        plain = @creative.comments.create!(content: "Hi", user: @user, topic: @main, skip_dispatch: true)
        assert_equal "Hi", SubTopicContext.prepend_to("Hi", plain)
        assert_equal "Hi", SubTopicContext.prepend_to("Hi", nil)

        reply = reply_in(sub_topic)
        @anchor.destroy!
        assert_equal "Hi", SubTopicContext.prepend_to("Hi", reply.reload)
      end

      test "skips the anchor and quoted passage after the message becomes private" do
        reply = reply_in(sub_topic(quote: "Second"))
        @anchor.update_columns(private: true)

        assert_equal "Thoughts?", SubTopicContext.prepend_to("Thoughts?", reply)
      end

      test "skips an anchor outside the parent topic and creative" do
        reply = reply_in(sub_topic(quote: "Second"))
        other = Creative.create!(description: "Other", user: @user)
        @anchor.update_columns(creative_id: other.id, topic_id: other.main_topic.id)

        assert_equal "Thoughts?", SubTopicContext.prepend_to("Thoughts?", reply)
      end

      private

      def sub_topic(quote: nil)
        Topics::SubTopicStarter.new(creative: @creative, user: @user, comment: @anchor, quote: quote).call.first
      end

      def reply_in(topic)
        @creative.comments.create!(content: "Reply", user: @user, topic: topic, skip_dispatch: true)
      end
    end
  end
end
