# frozen_string_literal: true

require "test_helper"

class ApprovalGateControllerTest < ActionDispatch::IntegrationTest
  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @user = users(:one)
    @creative = creatives(:tshirt)
    @creative.update!(user: @user)
    @user.update!(email_verified_at: Time.current)
    post session_path, params: { email: @user.email, password: "password" }
    @task = Collavre::Task.create!(name: "Approval", status: "pending_approval", agent: users(:ai_bot),
      creative: @creative, topic_id: @creative.main_topic.id,
      pending_tool_call: { kind: "approval_gate", tool_call_id: "gate-1" })
    @comment = @creative.comments.create!(user: @task.agent, approver: @user,
      topic_id: @task.topic_id, content: "Proceed?",
      action: { action: "approval_gate", task_id: @task.id, tool_call_id: "gate-1" }.to_json)
  end

  teardown do
    ActiveJob::Base.queue_adapter = @old_adapter
  end

  test "starting a sub-topic on a pending gate leaves the approval pending" do
    get creative_comments_path(@creative), params: { topic_id: @task.topic_id }
    assert_select "#comment_#{@comment.id}[data-sub-topic-startable=true] button.sub-topic-comment-btn"

    post creative_sub_topics_path(@creative), params: { comment_id: @comment.id }, as: :json

    assert_response :created
    assert_equal @comment.id, Collavre::Topic.find(response.parsed_body["id"]).anchor_comment_id
    assert_nil @comment.reload.action_executed_at
    assert_equal "pending_approval", @task.reload.status
  end

  test "pending gate renders approve deny and optional reason without editable action" do
    get creative_comments_path(@creative), params: { topic_id: @task.topic_id }
    assert_response :success
    assert_select "#comment_#{@comment.id}[data-approval-gate=true]" do
      assert_select ".pending-label svg", count: 1
      assert_select ".comment-approval-reason .approval-decisions .approve-comment-btn", count: 1
      assert_select ".deny-comment-btn", count: 1
      assert_select ".cancel-comment-btn", count: 1
      assert_select "textarea[data-approval-reason]", count: 1
      assert_select ".edit-comment-action-btn", count: 0
    end
  end

  test "Claude approval request renders as an approver-only gate" do
    @comment.update!(action: { action: "claude_channel_permission", kind: "approval_request", request_id: "claude-gate" }.to_json)
    get creative_comments_path(@creative), params: { topic_id: @task.topic_id }
    assert_response :success
    assert_select "#comment_#{@comment.id}[data-approval-gate=true]" do
      assert_select ".pending-label svg", count: 1
      assert_select ".comment-approval-reason .approval-decisions .approve-comment-btn", count: 1
      assert_select ".deny-comment-btn", count: 1
      assert_select ".cancel-comment-btn", count: 1
      assert_select "textarea[data-approval-reason]", count: 1
    end
  end

  test "cancel closes the native gate silently and cannot be reversed" do
    assert_no_difference("Collavre::Comment.count") do
      assert_no_enqueued_jobs only: Collavre::ApprovalGateResumeJob do
        post cancel_creative_comment_path(@creative, @comment), params: { reason: " Already merged " }, as: :json
      end
    end
    assert_response :success
    assert_select "#comment_#{@comment.id} .cancelled-label", 1
    assert_select ".approval-decisions, textarea[data-approval-reason]", 0
    assert_includes response.body, "Proceed?"
    assert_equal "Already merged", @comment.reload.approval_gate_reason
    assert_equal @user, @comment.action_executed_by
    assert @task.reload.cancelled?
    assert_nil @task.pending_tool_call
    %w[cancel approve deny].each do |action|
      post "/creatives/#{@creative.id}/comments/#{@comment.id}/#{action}", as: :json
      assert_response :unprocessable_entity
    end
  end

  test "cancel never closes a superseding gate" do
    @task.update!(pending_tool_call: { kind: "approval_gate", tool_call_id: "other" })
    post cancel_creative_comment_path(@creative, @comment)
    assert_response :unprocessable_entity
    assert @task.reload.pending_approval?
    assert_nil @comment.reload.action_executed_at
  end

  test "cancel is unavailable for relayed tool permissions" do
    @comment.update!(action: { action: "claude_channel_permission", request_id: "tool" }.to_json)
    post cancel_creative_comment_path(@creative, @comment)
    assert_response :forbidden
    assert_nil @comment.reload.action_executed_at
  end

  test "cancelled Claude request has no replayable decision" do
    @comment.update!(action: { action: "claude_channel_permission", kind: "approval_request",
      request_id: "claude", turn_finished: true }.to_json)
    assert_no_enqueued_jobs only: Collavre::ClaudeApprovalResumeJob do
      post cancel_creative_comment_path(@creative, @comment), params: { reason: "Obsolete" }
    end
    assert_response :success
    assert_select ".cancelled-label", 1
    assert_equal "Obsolete", @comment.reload.claude_channel_permission_reason
    refute @comment.rebroadcast_claude_channel_permission_decision
  end

  %w[approve deny].each do |action|
    test "#{action} records reason and returns decided UI once" do
      assert_enqueued_with(job: Collavre::ApprovalGateResumeJob) do
        post "/creatives/#{@creative.id}/comments/#{@comment.id}/#{action}", params: { reason: "<script>reason</script>" }, as: :json
      end
      assert_response :success
      assert_select action == "deny" ? ".denied-label" : ".approved-label", count: 1
      assert_select "script", count: 0
      assert_select "textarea[data-approval-reason]", count: 0
      assert_equal "<script>reason</script>", @comment.reload.approval_gate_reason
      assert_equal @user.id, @task.reload.pending_tool_call.dig("decision", "decided_by")
      post "/creatives/#{@creative.id}/comments/#{@comment.id}/#{action}", as: :json
      assert_response :unprocessable_entity
    end
  end

  %w[approve deny].each do |action|
    test "async #{action} succeeds and recovers when resume enqueue fails" do
      gateway = Collavre::AgentGateway.create!(name: "Test", owner: @user, base_url: "https://gateway.example.com",
        admin_key: "test", completion_key: "test", tenant_id: "test")
      @task.agent.update!(agent_gateway: gateway, llm_vendor: "cli_proxy", llm_model: "codex", created_by_id: @user.id)
      Collavre::CreativeShare.create!(creative: @creative, user: @task.agent, permission: "feedback")
      @task.update!(status: "done", pending_tool_call: nil)
      @comment.update!(action: @comment.approval_gate_action.merge("mode" => "async").to_json,
        async_approval_task_id: @task.id)
      attempted = false
      Collavre::AsyncApprovalResumeJob.stub(:perform_later, lambda { |id|
        assert_equal @comment.id, id
        attempted = true
        raise "Queue unavailable"
      }) do
        post "/creatives/#{@creative.id}/comments/#{@comment.id}/#{action}", params: { reason: "Reviewed" }, as: :json
      end
      assert attempted
      assert_response :success
      assert_select action == "deny" ? ".denied-label" : ".approved-label", count: 1
      assert @comment.reload.async_approval_recovery_pending?
      assert_equal @user, @comment.action_executed_by
      assert_equal "Reviewed", @comment.approval_gate_reason
      assert @task.reload.done?
      assert_difference("Collavre::Task.count", 1) { Collavre::AsyncApprovalSweepJob.perform_now }
      assert_no_difference("Collavre::Task.count") { Collavre::AsyncApprovalSweepJob.perform_now }
    end
  end

  test "non-approver cannot decide and approval payload cannot be edited" do
    @comment.update!(approver: users(:two))
    post cancel_creative_comment_path(@creative, @comment)
    assert_response :forbidden
    post "/creatives/#{@creative.id}/comments/#{@comment.id}/approve", as: :json
    assert_response :forbidden
    post "/creatives/#{@creative.id}/comments/#{@comment.id}/deny", as: :json
    assert_response :forbidden
    patch "/creatives/#{@creative.id}/comments/#{@comment.id}/update_action", params: { comment: { action: '{"action":"execute_tool"}' } }, as: :json
    assert_response :forbidden
    assert_nil @comment.reload.action_executed_at
  end

  test "cancelled task rejects late response" do
    @task.update!(status: "cancelled")
    post "/creatives/#{@creative.id}/comments/#{@comment.id}/deny", as: :json
    assert_response :unprocessable_entity
    assert_nil @comment.reload.action_executed_at
  end
end
