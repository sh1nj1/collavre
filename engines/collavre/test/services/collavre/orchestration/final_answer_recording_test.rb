# frozen_string_literal: true

require "test_helper"

module Collavre
  module Orchestration
    # Every writer of a turn's answer stamps the execution that produced it.
    class FinalAnswerRecordingTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @agent = users(:ai_bot)
        @creative = Creative.create!(description: "Recording", user: @user)
        @topic = @creative.main_topic
        @original = comment(@user, "Request")
        @task = Task.create!(name: "Child", agent: @agent, creative: @creative, topic_id: @topic.id, status: "running",
                             trigger_event_payload: { ExecutionFence::GENERATION_KEY => "gen-1" })
      end

      test "a finalized placeholder and a newly created reply carry the generation" do
        placeholder = comment(@agent, Comment::STREAMING_PLACEHOLDER_CONTENT)
        assert_equal "gen-1", generation_after("reply_created") { finalize(placeholder) }
        assert_equal "gen-1", generation_after("reply_created") { finalize(nil) }
      end

      test "a partial reply kept on cancellation carries the generation" do
        manager = AiAgent::AgentLifecycleManager.new(task: @task, agent: @agent, creative: @creative)
        assert_equal("gen-1", generation_after("reply_created") do
          manager.handle_cancelled(reply_comment: comment(@agent, "Half"), response_content: "Half")
        end)
      end

      test "a review revision carries the generation" do
        quoted = comment(@agent, "Draft")
        assert_equal("gen-1", generation_after("review_updated") do
          AiAgent::ReviewHandler.new(@original, @agent).record_revision(quoted, "Better", @task, nil)
        end)
      end

      test "a Claude Channel completion carries the generation" do
        answer = comment(@agent, "Done")
        assert_equal("gen-1", generation_after("completion") do
          AiAgent::TaskClaimService.new.finalize(agent: @agent, task: @task, comment: answer)
        end)
        assert_equal answer, FinalAnswer.comment_for(@task.reload)
      end

      private

      def comment(user, content)
        @creative.comments.create!(topic: @topic, user: user, content: content, skip_dispatch: true)
      end

      def finalize(placeholder)
        AiAgent::ResponseFinalizer.new(task: @task, agent: @agent, original_comment: @original,
                                       reply_comment: placeholder, response_content: "Answer").finalize
      end

      def generation_after(type)
        yield
        @task.task_actions.where(action_type: type).order(:id).last.payload[ExecutionFence::GENERATION_KEY]
      end
    end
  end
end
