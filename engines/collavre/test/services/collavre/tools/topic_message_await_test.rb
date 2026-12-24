# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/response_await_helper"

module Collavre
  module Tools
    class TopicMessageAwaitTest < ActiveSupport::TestCase
      include ResponseAwaitHelper

      setup { setup_response_await }
      teardown { teardown_response_await }

      test "without await_response nothing is recorded and the result is unchanged" do
        result = post_message
        assert_not result.key?(:await_response)
        assert_nil the_await
        assert_not post_message(await_response: false).key?(:await_response)
      end

      test "await_response records the instruction and tells the agent to end its turn" do
        result = nil
        assert_enqueued_jobs(1, only: AiAgentJob) { result = post_message(await_response: true) }

        assert_equal "pending", result.dig(:await_response, :status)
        assert_equal I18n.t("collavre.response_await.pending"), result.dig(:await_response, :instruction)
        assert_equal result[:comment_id], the_await.payload["comment_id"]
        assert_equal "pending", the_await.status
        assert @parent.reload.running?
      end

      test "a CLI turn names its task and the dispatch joins that task's event chain" do
        Current.agent_turn = nil
        assert_error("invalid_task") { post_message(await_response: true) }
        assert_error("invalid_task") { post_message(await_response: true, task_id: -1) }

        envelope = nil
        dispatch = SystemEvents::Dispatcher.method(:dispatch)
        SystemEvents::Dispatcher.stub(:dispatch, ->(event, payload, **options) {
          envelope = SystemEvents::Envelope.in(payload)
          dispatch.call(event, payload, **options)
        }) { delegate(task_id: @parent.id) }

        assert the_await
        assert_equal SystemEvents::Envelope.in(@parent.trigger_event_payload).id, envelope.causation_id
      end

      test "the agent's creator may delegate for a delegated Claude Channel turn but a stranger may not" do
        Current.agent_turn = nil
        @parent.update_columns(status: "delegated")
        CreativeShare.create!(creative: @creative, user: users(:two), permission: :write, shared_by: @owner)
        Current.user = users(:two)
        assert_error("invalid_task") { post_message(await_response: true, task_id: @parent.id) }

        Current.user = @owner
        delegate(task_id: @parent.id)
        assert the_await
      end

      test "a task's agent without the tool cannot await through its creator's token" do
        Current.agent_turn = nil
        Current.user = @owner
        @parent_agent.update!(tools: [])
        assert_raises(PermissionDeniedError) { post_message(await_response: true, task_id: @parent.id) }
        assert_nil the_await
      end

      test "a turn that is not executing cannot await" do
        %w[done failed suspended queued].each do |status|
          @parent.update_columns(status: status)
          assert_error("invalid_task") { post_message(await_response: true) }
        end
      end

      test "one turn awaits one response and a rejected second call posts nothing" do
        delegate
        assert_no_difference("Comment.count") { assert_error("already_awaiting") { post_message(await_response: true) } }
      end

      test "awaiting in the parent's own topic, in a workflow step or with a request to a person is rejected" do
        Current.user = @owner
        Current.agent_turn = nil
        assert_error("same_topic") { post_message(topic_id: @home.id, await_response: true, task_id: @parent.id) }
        assert_error("person_request") do
          post_message(await_response: true, task_id: @parent.id, quoted_comment_id: @request.id, review_type: "question")
        end
        chain = Workflow::Chain.create!(correlation_id: SecureRandom.uuid, creative_id: @creative.id, root_depth: 0)
        execution = Workflow::Execution.create!(chain: chain, context: {}, input_event_id: "event", rule_id: 1, rule_snapshot: {})
        @parent.update_columns(workflow_execution_id: execution.id)
        assert_error("workflow") { post_message(await_response: true, task_id: @parent.id) }
      end

      test "a message no agent would answer is rejected and not posted" do
        @work.update!(primary_agent: nil)
        User.where.not(llm_vendor: nil).update_all(routing_expression: nil)
        assert_no_difference([ "Comment.count", "TaskAction.count" ]) do
          assert_error("no_responder") { post_message(await_response: true) }
        end
      end

      test "a creator's token is held to the same rule, so the turn keeps its await" do
        Current.agent_turn = nil
        Current.user = @owner
        @work.update!(primary_agent: nil)
        User.where.not(llm_vendor: nil).update_all(routing_expression: nil)
        assert_no_difference([ "Comment.count", "TaskAction.count" ]) do
          assert_error("no_responder") { post_message(await_response: true, task_id: @parent.id) }
        end

        @work.update!(primary_agent: @child_agent)
        assert_enqueued_jobs(1, only: AiAgentJob) { delegate(task_id: @parent.id) }
        assert the_await
      end

      test "messages exist in both languages" do
        %w[pending notice context answer no_answer truncated instruction_label task_context
           errors.invalid_task errors.already_awaiting errors.same_topic errors.workflow
           errors.person_request errors.no_responder].each do |key|
          %i[en ko].each { |locale| assert I18n.exists?("collavre.response_await.#{key}", locale), "#{locale} #{key}" }
        end
      end

      private

      def assert_error(key, &)
        error = assert_raises(ArgumentError, &)
        assert_equal I18n.t("collavre.response_await.errors.#{key}"), error.message
      end
    end
  end
end
