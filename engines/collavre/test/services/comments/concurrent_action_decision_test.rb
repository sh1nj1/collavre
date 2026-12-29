# frozen_string_literal: true

require "test_helper"
require_relative "../../support/comment_action_reads"

module Collavre
  # Real transactions on separate connections: the comment lock, not test
  # ordering, has to keep a second decision out.
  class ConcurrentActionDecisionTest < ActiveSupport::TestCase
    include CommentActionReads

    self.use_transactional_tests = false

    setup do
      @old_adapter = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      @existing_creative_ids = Creative.ids
      @existing_change_set_ids = CreativeChangeSet.ids
      @user = users(:one)
      @agent = users(:ai_bot)
      @agent_columns = @agent.attributes.slice("agent_gateway_id", "llm_vendor", "llm_model", "created_by_id")
      @gateway = AgentGateway.create!(name: "Concurrency", owner: @user, base_url: "https://gateway.example.com",
                                      admin_key: "test", completion_key: "test", tenant_id: "test")
      @gateway.update!(health_status: :ok, health_checked_at: Time.current)
      @agent.update!(agent_gateway: @gateway, llm_vendor: "cli_proxy", llm_model: "codex", created_by_id: @user.id)
      @creative = Creative.create!(description: "Concurrent decisions", user: @user)
      CreativeShare.create!(creative: @creative, user: @agent, permission: "feedback")
      @topic = @creative.main_topic
    end

    teardown do
      Task.where(creative: @creative).destroy_all
      Comment.where(creative_id: @creative.id).destroy_all
      @creative.topics.destroy_all
      Creative.where.not(id: @existing_creative_ids).order(id: :desc).destroy_all
      @agent.update_columns(@agent_columns)
      CreativeChangeSet.where.not(id: @existing_change_set_ids).destroy_all
      @gateway.destroy!
      ActiveJob::Base.queue_adapter = @old_adapter
    end

    test_both_reads "concurrent approvals execute the action once" do
      comment = create_action
      results = race(4) { Comments::ActionExecutor.new(comment: Comment.find(comment.id), executor: @user).call }

      assert_equal 3, results.grep(Comments::ActionExecutor::ExecutionError).size, results.inspect
      assert_equal 1, @creative.children.count
      assert_decided_once(comment)
    end

    test_both_reads "a concurrent approval and denial record one decision" do
      gate = create_async_gate
      decisions = %w[approved denied approved denied]
      results = race(4) { |index| Comments::ApprovalGateDecision.new(Comment.find(gate.id), @user).call(decisions[index]) }

      assert_equal 3, results.grep(Comments::ApprovalGateDecision::InvalidDecision).size, results.inspect
      assert_decided_once(gate)
      assert Comment.uncached { Comment.find(gate.id).async_approval_recovery_pending? }
    end

    test_both_reads "concurrent recovery and delivery start one continuation" do
      gate = create_async_gate
      Comments::ApprovalGateDecision.new(gate, @user).call("approved")
      race(4) { |index| index.even? ? AsyncApprovalSweepJob.perform_now : AsyncApprovalResumeJob.perform_now(gate.id) }

      assert_equal 1, Task.where(creative: @creative, trigger_event_name: "async_approval").count
      assert(Comment.uncached { CommentActionAudit.new.consistent? })
    end

    test_both_reads "deleting a comment during its approval leaves no state behind" do
      comment = create_action
      race(2) do |index|
        next destroy_retrying_deadlock(comment.id) if index.zero?

        Comments::ActionExecutor.new(comment: Comment.find(comment.id), executor: @user).call
      end

      assert_not Comment.exists?(comment.id)
      assert_not CommentAction.exists?(comment_id: comment.id)
      assert_operator @creative.children.count, :<=, 1
    end

    test_both_reads "the comment lock reads state committed after the query cache was filled" do
      comment = create_action
      Comment.cache do
        waiting = Comment.find(comment.id)
        waiting.action
        waiting.action_decided?
        in_thread { Comment.find(comment.id).update!(action: '{"resume_task_id":1}', async_approval_recovery_pending: true) }

        waiting.with_lock do
          assert_equal '{"resume_task_id":1}', waiting.action
          assert waiting.async_approval_recovery_pending?
        end
      end
    end

    test_both_reads "withdrawing a gate sees the continuation another process just recorded" do
      gate = create_async_gate
      Comments::ApprovalGateDecision.new(gate, @user).call("approved")
      Comment.cache do
        stale = Comment.find(gate.id)
        stale.approval_gate_action
        in_thread { AsyncApprovalResumeJob.perform_now(gate.id) }
        stale.destroy!
      end
      assert_equal %w[cancelled], Task.uncached { Task.where(creative: @creative, trigger_event_name: "async_approval").pluck(:status) }
    end

    private

    def in_thread(&block) = Thread.new { Rails.application.executor.wrap(&block) }.join

    # PostgreSQL may roll the deletion back as the victim of a deadlock with the
    # approval. Nothing is half-deleted then, so deleting again must succeed.
    def destroy_retrying_deadlock(comment_id)
      Comment.find(comment_id).destroy!
    rescue ActiveRecord::Deadlocked
      retry
    end

    def create_action
      Comment.create!(creative: @creative, topic: @topic, user: @agent, approver: @user, content: "Create it?",
                      action: { action: "create_creative", parent_id: @creative.id,
                                attributes: { description: "Created once" } }.to_json)
    end

    def create_async_gate
      task = Task.create!(name: "Codex", agent: @agent, creative: @creative, topic_id: @topic.id, status: "done",
                          trigger_event_payload: { "topic" => { "id" => @topic.id } })
      Comment.create!(creative: @creative, topic: @topic, user: @agent, approver: @user, content: "Deploy?",
                      async_approval_task_id: task.id,
                      action: { action: "approval_gate", mode: "async", task_id: task.id,
                                request_id: SecureRandom.uuid }.to_json)
    end

    # Starts every thread at the same moment and returns each result or error.
    def race(count)
      start = Concurrent::CyclicBarrier.new(count)
      Array.new(count) do |index|
        Thread.new do
          Rails.application.executor.wrap do
            Current.user = @user
            start.wait(10)
            yield index
          rescue StandardError => e
            e
          end
        end
      end.map(&:value)
    end

    def assert_decided_once(comment)
      # Other threads wrote these rows; this thread's query cache cannot know.
      stored, copy = Comment.uncached { [ Comment.find(comment.id), CommentAction.find_by!(comment_id: comment.id) ] }
      assert stored[:action_executed_at].present?
      assert_equal [ stored[:action], stored[:action_executed_at], @user.id ],
                   copy.values_at(:payload, :executed_at, :executed_by_id)
    end
  end
end
