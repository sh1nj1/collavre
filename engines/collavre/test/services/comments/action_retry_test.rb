# frozen_string_literal: true

require "test_helper"
require_relative "../../support/comment_action_reads"

module Collavre
  class ActionRetryTest < ActiveSupport::TestCase
    include CommentActionReads

    setup do
      @user = users(:one)
      @creative = Creative.create!(description: "Retry", user: @user)
    end

    def create_action
      Comment.create!(creative: @creative, user: users(:ai_bot), approver: @user, content: "Create it?",
                      action: { action: "create_creative", parent_id: @creative.id,
                                attributes: { description: "Created once" } }.to_json)
    end

    def execute(comment) = Comments::ActionExecutor.new(comment: Comment.find(comment.id), executor: @user).call

    test_both_reads "a failed execution can be retried and then runs once" do
      comment = create_action
      Comments::ActionExecutor::ExecutionContext.stub(:new, ->(*) { raise "tool failed" }) do
        assert_raises(Comments::ActionExecutor::ExecutionError) { execute(comment) }
      end
      refute Comment.find(comment.id).action_decided?

      execute(comment)
      assert_raises(Comments::ActionExecutor::ExecutionError) { execute(comment) }
      assert_equal 1, @creative.children.count
    end

    test_both_reads "a decision missing from the copy is never executed again" do
      comment = create_action
      execute(comment)
      CommentAction.where(comment_id: comment.id).update_all(executed_at: nil, executed_by_id: nil)

      assert_raises(Comments::ActionExecutor::ExecutionError) { execute(comment) }
      assert_equal 1, @creative.children.count
    end

    test_both_reads "resending keeps a prompt that was decided while its lock was awaited" do
      agent = users(:ai_bot)
      source = @creative.comments.create!(user: @user, content: "Run it", topic: @creative.main_topic, skip_dispatch: true)
      Task.create!(name: "Work", agent: agent, creative: @creative, topic_id: source.topic_id, status: "delegated",
                   trigger_event_payload: source.dispatch_payload, pending_tool_call: { "request_id" => "r1" })
      prompt = @creative.comments.create!(
        user: agent, topic_id: source.topic_id, content: "Allow?", approver: @user,
        action: { action: Comment::ClaudeChannelPermission::ACTION_TYPE, request_id: "r1" }.to_json
      )
      # Only the side that is not read knows the decision, so the filter selects
      # the prompt just as it does when the decision commits after the filter ran.
      if CommentAction.read_enabled?
        Comment.where(id: prompt.id).update_all(action_executed_at: Time.current)
      else
        CommentAction.where(comment_id: prompt.id).update_all(executed_at: Time.current)
      end
      CommentResendService.new(comment: source, user: @user).call
      assert Comment.exists?(prompt.id)
    end
  end
end
