# frozen_string_literal: true

require "test_helper"
require_relative "../../support/comment_action_reads"

module Collavre
  class CommentActionTest < ActiveSupport::TestCase
    include CommentActionReads

    setup do
      @user = users(:one)
      @creative = Creative.create!(description: "Action state", user: @user)
    end

    def create_comment(**attributes)
      Comment.create!(creative: @creative, user: @user, content: "Proceed?", skip_dispatch: true, **attributes)
    end

    def state(comment) = CommentAction.find_by(comment_id: comment.id)

    test "an ordinary message has no action row" do
      comment = create_comment
      comment.update!(content: "Edited")
      assert_nil state(comment)
    end

    test "every action column is copied when a comment is created and updated" do
      comment = create_comment(action: '{"action":"approve_tool"}', async_approval_task_id: 12)
      assert_equal [ '{"action":"approve_tool"}', 12, false, nil ],
                   state(comment).values_at(:payload, :approval_task_id, :recovery_pending, :executed_at)

      decided_at = Time.current.change(usec: 123_456)
      comment.update!(action: "{}", action_executed_at: decided_at, action_executed_by: @user,
                      async_approval_recovery_pending: true)
      assert_equal [ "{}", decided_at, @user.id, true, 12 ],
                   state(comment).values_at(:payload, :executed_at, :executed_by_id, :recovery_pending, :approval_task_id)
      assert_equal 1, CommentAction.where(comment_id: comment.id).count
    end

    test "a stale record copies the stored values of columns it did not change" do
      stale = create_comment(action: "{}")
      Comment.find(stale.id).update!(action_executed_at: Time.current, action_executed_by: @user)
      stale.update!(async_approval_recovery_pending: true)

      assert state(stale).executed_at.present?
      assert_equal @user.id, state(stale).executed_by_id
    end

    test "the first change after a missed copy restores the whole row" do
      comment = create_comment(action: "{}", async_approval_task_id: 5)
      CommentAction.delete_all
      comment.update!(async_approval_recovery_pending: true)
      assert_equal [ "{}", 5, true ], state(comment).values_at(:payload, :approval_task_id, :recovery_pending)
    end

    test "both sides roll back together" do
      comment = create_comment(action: "{}")
      Comment.transaction(requires_new: true) do
        comment.update!(action_executed_at: Time.current)
        assert state(comment).executed_at
        raise ActiveRecord::Rollback
      end
      assert_nil state(comment).executed_at
      assert_nil Comment.find(comment.id)[:action_executed_at]
    end

    test "a failed copy rejects the write to the comment" do
      comment = create_comment(action: "{}")
      CommentAction.stub(:upsert, ->(*, **) { raise ActiveRecord::StatementInvalid, "copy failed" }) do
        assert_raises(ActiveRecord::StatementInvalid) { comment.update!(action_executed_at: Time.current) }
      end
      assert_nil Comment.find(comment.id)[:action_executed_at]
    end

    test "copying a comment that is gone does nothing" do
      assert_no_difference("CommentAction.count") { CommentAction.copy_from_comment!(-1) }
    end

    test "deleting the comment removes the row even without callbacks" do
      destroyed = create_comment(action: "{}")
      deleted = create_comment(action: "{}")
      destroyed.destroy!
      Comment.where(id: deleted.id).delete_all
      assert_nil state(destroyed)
      assert_nil state(deleted)
    end

    test "deleting the executor keeps the execution time on both sides" do
      executor = User.create!(name: "Executor", email: "executor@example.test", password: "password123")
      comment = create_comment(action: "{}", action_executed_at: Time.current, action_executed_by: executor)
      executor.destroy!
      assert_nil state(comment).executed_by_id
      assert state(comment).executed_at
      assert CommentActionAudit.new.consistent?
    end

    test "the read switch defaults to comments" do
      { nil => false, "" => false, "false" => false, "true" => true, "1" => true }.each do |value, expected|
        with_comment_action_reads(value) { assert_equal expected, CommentAction.read_enabled? }
      end
    end

    test "instances read the side the switch selects" do
      comment = create_comment(action: "legacy")
      executed_at = Time.current.change(usec: 0)
      state(comment).update!(payload: "copied", executed_at: executed_at, executed_by: @user,
                             recovery_pending: true, approval_task_id: 9)

      with_comment_action_reads(false) do
        legacy = Comment.find(comment.id)
        assert_equal [ "legacy", nil, nil, nil, false, nil ], action_state_of(legacy)
        refute legacy.async_approval_recovery_pending?
      end
      with_comment_action_reads(true) do
        copied = Comment.find(comment.id)
        assert_equal [ "copied", executed_at, @user.id, @user, true, 9 ], action_state_of(copied)
        assert copied.async_approval_recovery_pending?
      end
    end

    test "unsaved assignments and unsaved records are read from the comment" do
      with_comment_action_reads(true) do
        built = Comment.new(action: "new", action_executed_by: @user)
        assert_equal [ "new", @user ], [ built.action, built.action_executed_by ]

        comment = create_comment(action: "{}")
        comment.action = "pending"
        assert_equal "pending", comment.action
        comment.save!
        assert_equal "pending", comment.action
        comment.destroy!
        assert_equal "pending", comment.action
        assert_nil create_comment.action
      end
    end

    test_both_reads "queries select the same comments" do
      plain = create_comment
      undecided = create_comment(action: '{"request_id":"a_1"}', async_approval_task_id: 7)
      decided = create_comment(action: '{"request_id":"b%2"}', action_executed_at: Time.current,
                               async_approval_recovery_pending: true)
      copy = create_comment(quoted_comment: undecided)
      scope = Comment.where(creative_id: @creative.id)

      assert_equal [ undecided, decided ], scope.with_approval_action.order(:id)
      assert_equal [ undecided ], scope.with_approval_action.action_undecided.to_a
      assert_equal [ decided ], scope.action_decided.to_a
      assert_equal [ decided ], scope.async_recovery_pending.to_a
      assert_equal [ undecided ], scope.for_async_approval_task(7).to_a
      assert_equal [ undecided, decided ], scope.action_mentioning(%w[a_1 b%2]).order(:id)
      assert_empty scope.action_mentioning(%w[aX1])
      assert_equal [ plain ], scope.without_approval_action.to_a
      assert_not_includes scope.without_approval_action, copy
    end

    test_both_reads "a decision on either side counts as decided" do
      comment = create_comment(action: "{}")
      refute comment.action_decided?
      Comment.where(id: comment.id).update_all(action_executed_at: Time.current)
      assert Comment.find(comment.id).action_decided?

      Comment.where(id: comment.id).update_all(action_executed_at: nil)
      state(comment).update!(executed_at: Time.current)
      assert Comment.find(comment.id).action_decided?
    end

    test_both_reads "a private approval stays hidden from everyone but its author and approver" do
      approver = users(:two)
      outsider = User.create!(name: "Outsider", email: "outsider@example.test", password: "password123")
      comment = create_comment(action: '{"action":"update_creative"}', private: true, approver: approver)

      [ @user, approver ].each { |user| assert_includes Comment.visible_to(user), comment }
      assert_not_includes Comment.visible_to(outsider), comment
      assert_not_includes Comment.public_only, comment
      assert_equal :not_allowed, comment.approval_status(outsider)
      assert_raises(Comments::ActionExecutor::ExecutionError) do
        Comments::ActionExecutor.new(comment: comment, executor: outsider).call
      end
      refute comment.reload.action_decided?
    end

    private

    def action_state_of(comment)
      [ comment.action, comment.action_executed_at, comment.action_executed_by_id, comment.action_executed_by,
        comment.async_approval_recovery_pending, comment.async_approval_task_id ]
    end
  end
end
