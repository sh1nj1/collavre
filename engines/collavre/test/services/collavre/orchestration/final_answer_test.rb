# frozen_string_literal: true

require "test_helper"

module Collavre
  module Orchestration
    class FinalAnswerTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @agent = users(:ai_bot)
        @creative = Creative.create!(description: "Final answer", user: @user)
        @topic = @creative.main_topic
        @task = Task.create!(name: "Child", agent: @agent, creative: @creative, topic_id: @topic.id, status: "done",
                             trigger_event_payload: { ExecutionFence::GENERATION_KEY => "current" })
      end

      test "returns the reply recorded by the current execution, not one from an interrupted attempt" do
        old = reply("Before the interruption")
        record("reply_created", comment_id: old.id, generation: "earlier")
        assert_nil FinalAnswer.comment_for(@task)

        final = reply("The answer")
        record("reply_created", comment_id: final.id)
        record("reply_created", comment_id: old.id, generation: "earlier")
        assert_equal final, FinalAnswer.comment_for(@task)
      end

      test "accepts a Claude Channel completion and ignores a completion without a comment" do
        final = reply("Channel answer")
        record("completion", comment_id: final.id)
        @task.task_actions.create!(action_type: "completion", status: "done",
          payload: { "response" => "text", ExecutionFence::GENERATION_KEY => "current" })

        assert_equal final, FinalAnswer.comment_for(@task)
      end

      test "prefers an actual reply over a revision of an earlier message" do
        revised = reply("Revised")
        record("review_updated", quoted_comment_id: revised.id)
        assert_equal revised, FinalAnswer.comment_for(@task)

        final = reply("Reply")
        record("reply_created", comment_id: final.id)
        record("review_updated", quoted_comment_id: revised.id)
        assert_equal final, FinalAnswer.comment_for(@task)
      end

      test "a partial, deleted, private or blank reply is not a final answer" do
        partial = reply("Half")
        record("reply_created", comment_id: partial.id, partial: true)
        assert_nil FinalAnswer.comment_for(@task)

        gone = reply("Gone")
        record("reply_created", comment_id: gone.id)
        assert_equal gone, FinalAnswer.comment_for(@task)
        gone.update_columns(content: " ")
        assert_nil FinalAnswer.comment_for(@task)
        gone.update_columns(content: "Hidden", private: true)
        assert_nil FinalAnswer.comment_for(@task)
        gone.destroy!
        assert_nil FinalAnswer.comment_for(@task)
      end

      test "only a done task has a final answer" do
        record("reply_created", comment_id: reply("Answer").id)

        (Task.statuses.keys - [ "done" ]).each do |status|
          @task.update_columns(status: status)
          assert_nil FinalAnswer.comment_for(@task), status
        end
      end

      test "a login prompt, an undelivered request and a provider error are not final answers" do
        final = reply("Text")
        record("reply_created", comment_id: final.id)
        payload = @task.trigger_event_payload

        { "engine_login" => { "engine" => "codex" }, DeliveryRecord::HANDOFF_FAILED_KEY => true,
          ProviderFailure::KEY => { "kind" => "other", "comment_id" => final.id, "generation" => "current" } }.each do |key, value|
          @task.update_columns(trigger_event_payload: payload.merge(key => value))
          assert_nil FinalAnswer.comment_for(@task), key
        end

        stale = { "kind" => "other", "comment_id" => final.id, "generation" => "earlier" }
        @task.update_columns(trigger_event_payload: payload.merge(ProviderFailure::KEY => stale))
        assert_equal final, FinalAnswer.comment_for(@task)
      end

      private

      def reply(content)
        @creative.comments.create!(topic: @topic, user: @agent, content: content, skip_dispatch: true)
      end

      def record(type, generation: "current", **payload)
        @task.task_actions.create!(action_type: type, status: "done",
          payload: payload.merge(ExecutionFence::GENERATION_KEY => generation))
      end
    end
  end
end
