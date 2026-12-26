# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/workflow_creative_helper"

module Collavre
  module Orchestration
    # A workflow instruction is posted under a person's name and owned by its own
    # workflow task. A waiter ahead of that task must not take it as its trigger.
    class DeferredWorkflowInstructionTest < ActiveSupport::TestCase
      include WorkflowCreativeHelper
      include ActiveJob::TestHelper

      INSTRUCTION = "Request squash merge approval."

      setup do
        @adapter = ActiveJob::Base.queue_adapter
        ActiveJob::Base.queue_adapter = :test
        @owner, @agent = users(:one), users(:ai_bot)
        @agent.update!(endpoint_health_status: :online, endpoint_health_checked_at: Time.current)
        workflow = create_rule_container
        @creative = create_workflow_creative(description: "PR work", data: { "context_ids" => [ workflow.id ] })
        @topic = @creative.topics.create!(name: "PR topic", user: @owner)
        CreativeShare.create!(creative: @creative, user: @agent, shared_by: @owner, permission: :feedback)
        rule = create_workflow_rule(parent: workflow, event: "github.mergeable", description: INSTRUCTION,
          handler: { "type" => "agent", "agent_ids" => [ @agent.id ] })
        rule.update!(data: rule.data.deep_merge("workflow_rule" => { "topic_source" => "event" }))
        @holder = Task.create!(name: "Holder", status: "running", trigger_event_name: "comment_created",
          agent: @agent, topic_id: @topic.id, creative_id: @creative.id,
          trigger_event_payload: { "creative" => { "id" => @creative.id }, "topic" => { "id" => @topic.id } })
      end

      teardown { ActiveJob::Base.queue_adapter = @adapter }

      test "a waiter started by a person keeps its own trigger" do
        assert_instruction_answered_once(post(@owner, "Check the logs"))
      end

      test "a waiter started by an integration without a user keeps its own trigger" do
        assert_instruction_answered_once(post(nil, "Codecov report"))
      end

      test "a waiter does not read an instruction another of its tasks will answer" do
        waiter = park(post(@owner, "Check the logs"))
        workflow_task, = fire_rule
        prompts = {}

        drain { |task| prompts[task.id] = prompt(task) }

        assert_not_includes prompts.fetch(waiter.id), INSTRUCTION
        assert_includes prompts.fetch(workflow_task.id), INSTRUCTION
      end

      test "an instruction whose task is not created yet is not read either" do
        waiter = park(post(@owner, "Check the logs"))
        execution = admit_rule

        assert_empty execution.tasks
        assert_not_includes prompt(waiter), INSTRUCTION
      end

      test "an instruction for another agent is not taken as a trigger" do
        other = User.create!(name: "Other agent", email: "other-agent@example.test", password: "password123",
          llm_vendor: "google", llm_model: "gemini-1.5-flash", searchable: true)
        first = post(@owner, "Check the logs")
        waiter = park(first)
        instruction = post(@owner, "@#{other.name}: #{INSTRUCTION}")
        instruction.create_authorship!(source: "workflow_start")

        assert_equal [ [ waiter.id, first.id, [] ] ], drain
      end

      test "a waiter anchored on an instruction keeps it" do
        instruction = post(@owner, INSTRUCTION)
        instruction.create_authorship!(source: "workflow_start")
        waiter = park(instruction)

        assert_equal [ [ waiter.id, instruction.id, [] ] ], drain
      end

      # Control: moving forward onto an ordinary newer message is intended.
      test "a waiter still moves to a newer ordinary message" do
        first = post(@owner, "Check the logs")
        waiter = park(first)
        newer = post(@owner, "Only the error logs")

        assert_equal [ [ waiter.id, newer.id, [ first.id ] ] ], drain
      end

      private

      def assert_instruction_answered_once(comment)
        waiter = park(comment)
        workflow_task, instruction = fire_rule

        turns = drain

        assert_equal [ waiter.id, workflow_task.id ], turns.map(&:first)
        assert_equal [ workflow_task.id ],
          turns.select { |_, anchor, merged| [ anchor, *merged ].include?(instruction.id) }.map(&:first),
          "the instruction must be delivered as a trigger only to its own workflow task"
        assert_equal comment.id, turns.first.second
      end

      def post(user, content)
        Comment.create!(creative: @creative, topic: @topic, user: user, content: content,
          skip_default_user: true, skip_dispatch: true)
      end

      def park(comment)
        context = comment.dispatch_payload.deep_stringify_keys
        AiAgentJob.perform_now(@agent.id, "comment_created", context)
        Task.where(agent: @agent, topic_id: @topic.id, status: "queued").sole
      end

      def prompt(task)
        context = task.trigger_event_payload
        comment = Comment.find(context.dig("comment", "id"))
        AiAgent::MessageBuilder.new(agent: @agent, context: context, original_comment: comment, task: task)
          .build[:messages].flat_map { |message| message[:parts].pluck(:text) }.join("\n")
      end

      def fire_rule
        execution = admit_rule
        row = execution.admissions.sole
        Workflow::Recovery.execution(execution)
        WorkflowOutboxJob.perform_now(row.id, row.reload.claim_token)
        task = execution.tasks.sole
        assert_equal "queued", task.status
        [ task, Comment.find(row.context.dig("comment", "id")) ]
      end

      def admit_rule
        context = { "creative" => { "id" => @creative.id }, "topic" => { "id" => @topic.id },
                    "pr" => { "html_url" => "https://github.com/org/repo/pull/42", "head" => "abc123",
                              "ci" => "success", "mergeable" => true } }
        parent = SystemEvents::Envelope.root("github_pr_checked", source: "github_poll")
        outcome = SystemEvents::Dispatcher.dispatch_with_outcome("github.mergeable", context, source: "workflow", parent: parent)
        Workflow::Execution.find(outcome.workflow_execution_id)
      end

      # Finish the holder and run every promoted turn, replacing only the LLM call.
      # @return [Array] task id, trigger comment id and merged comment ids per turn
      def drain
        turns = []
        service = lambda do |task|
          payload = task.reload.trigger_event_payload
          yield task if block_given?
          turns << [ task.id, payload.dig("comment", "id"), Array(payload[TaskCoalescer::PAYLOAD_KEY]) ]
          Object.new.tap { |object| object.define_singleton_method(:call) { } }
        end
        AiAgentService.stub(:new, service) do
          perform_enqueued_jobs(only: AiAgentJob) do
            @holder.update!(status: "done")
            AgentOrchestrator.dequeue_next_for_topic(@topic.id, @creative.id)
          end
        end
        turns
      end
    end
  end
end
