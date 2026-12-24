# frozen_string_literal: true

require "test_helper"

module Collavre
  module Orchestration
    class ResponseContextTest < ActiveSupport::TestCase
      SCOPE = "collavre.response_await"

      setup do
        @context = { "comment" => { "content" => "Trigger" }, ResponseContext::KEY => {
          "status" => "done", "task_id" => 5, "comment_id" => 9, "topic_id" => 3, "agent" => "Child",
          "instruction" => "Research", "content" => "Option B" } }
      end

      test "puts the instruction and the answer in front of the trigger" do
        text = ResponseContext.prepend_to("Trigger", @context)
        assert_operator text.index("Research"), :<, text.index("Option B")
        assert_operator text.index("Option B"), :<, text.index("Trigger")
        assert_includes text, I18n.t("#{SCOPE}.answer")
      end

      test "says when there was no final answer or it was cut" do
        @context[ResponseContext::KEY].merge!("content" => nil)
        assert_includes ResponseContext.prepend_to("Trigger", @context), I18n.t("#{SCOPE}.no_answer")
        @context[ResponseContext::KEY].merge!("content" => "Long", "truncated" => true)
        assert_includes ResponseContext.prepend_to("Trigger", @context), I18n.t("#{SCOPE}.truncated", topic_id: 3)
      end

      test "leaves other turns alone" do
        assert_equal "Trigger", ResponseContext.prepend_to("Trigger", {})
        assert_equal "Trigger", ResponseContext.prepend_to("Trigger", nil)
      end

      test "both delivery paths carry the answer" do
        agent = users(:ai_bot)
        creative = Creative.create!(description: "Delivery", user: users(:one))
        CreativeShare.create!(creative: creative, user: agent, permission: "feedback")
        comment = creative.comments.create!(user: agent, content: "Trigger", skip_dispatch: true)
        @context.merge!(comment.dispatch_payload.deep_stringify_keys)

        built = AiAgent::MessageBuilder.new(agent: agent, context: @context, original_comment: comment).build
        assert_includes built[:messages].find { |m| m[:kind] == :trigger }[:parts].first[:text], "Option B"
        assert_includes AiAgent::ClaudeChannelAdapter.trigger_content(@context, agent), "Option B"
      end

      test "a long answer is cut and marked, and a restored dispatch does not inherit it" do
        long = "a" * (ResponseContext::CONTENT_LIMIT + 1)
        assert_equal [ ResponseContext::CONTENT_LIMIT, true ],
          ResponseContext.content_fields(long).then { |f| [ f["content"].length, f["truncated"] ] }
        assert_equal({ "content" => "short" }, ResponseContext.content_fields("short"))
        assert_includes DeliveryRecord::TURN_SCOPED_KEYS, ResponseContext::KEY
        assert_includes DeliveryRecord::TURN_SCOPED_KEYS, ResponseAwait::ORIGIN_KEY
      end
    end
  end
end
