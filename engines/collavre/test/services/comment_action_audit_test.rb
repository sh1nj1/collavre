# frozen_string_literal: true

require "test_helper"
require "rake"
require Rails.root.join("engines/collavre/db/migrate/20261225010100_backfill_comment_actions")

module Collavre
  class CommentActionAuditTest < ActiveSupport::TestCase
    setup do
      @old_adapter = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      @user = users(:one)
      @creative = Creative.create!(description: "Audit", user: @user)
      @decided_at = Time.current.change(usec: 654_321)
      @plain = create_comment
      # As a release without the copy leaves them, including rows that kept only
      # an execution record or only recovery data.
      @pending = create_legacy(action: '{"action":"create_creative"}')
      @executed = create_legacy(action: "{}", action_executed_at: @decided_at, action_executed_by_id: @user.id)
      @history_only = create_legacy(action_executed_at: @decided_at)
      @executor_only = create_legacy(action_executed_by_id: @user.id)
      @recovery_only = create_legacy(async_approval_recovery_pending: true)
      @task_only = create_legacy(async_approval_task_id: 42)
      @malformed = create_legacy(action: "not json")
      @legacy = [ @pending, @executed, @history_only, @executor_only, @recovery_only, @task_only, @malformed ]
      @audit = CommentActionAudit.new
    end

    teardown { ActiveJob::Base.queue_adapter = @old_adapter }

    def create_comment
      Comment.create!(creative: @creative, user: @user, content: "History", skip_dispatch: true)
    end

    def create_legacy(**columns) = create_comment.tap { |comment| comment.update_columns(columns) }

    def assert_all_copied
      assert @audit.consistent?, @audit.differences.inspect
      assert_equal @audit.totals[:comments], @audit.totals[:comment_actions]
      @legacy.each do |comment|
        stored = Comment.find(comment.id)
        copy = CommentAction.find_by!(comment_id: comment.id)
        CommentAction::COLUMNS.each do |from, to|
          expected = stored[from]
          expected.nil? ? assert_nil(copy[to]) : assert_equal(expected, copy[to])
        end
      end
      assert_nil CommentAction.find_by(comment_id: @plain.id)
    end

    test "missing rows are reported and reconciled without executing anything" do
      assert_equal @legacy.size, @audit.differences[:missing]
      assert_no_enqueued_jobs do
        assert_no_difference([ "Creative.count", "Task.count" ]) { assert_equal @legacy.size, @audit.reconcile! }
      end
      assert_all_copied
      assert_equal 0, @audit.reconcile!
    end

    test "the migration copies every kind of row and can run again" do
      migration = BackfillCommentActions.new
      assert_no_enqueued_jobs do
        assert_no_difference([ "Creative.count", "Task.count" ]) { 2.times { migration.up } }
      end
      assert_all_copied
      assert_nothing_raised { migration.down }
    end

    test "the migration skips a comment deleted after it was selected" do
      assert_no_difference("CommentAction.count") { assert_empty BackfillCommentActions.new.send(:copy, [ -1 ], "FOR UPDATE") }
    end

    test "the migration waits for rows another transaction held during the batch" do
      migration = BackfillCommentActions.new
      copy = migration.method(:copy)
      held = ->(ids, lock) { copy.call(lock.include?("SKIP LOCKED") ? ids - [ @pending.id ] : ids, lock) }
      migration.stub(:copy, held) { migration.up }
      assert_all_copied
    end

    test "each differing column is counted and comments win" do
      @audit.reconcile!
      { payload: "changed", executed_at: 1.day.ago, executed_by_id: users(:two).id,
        recovery_pending: true, approval_task_id: 1 }.each do |column, value|
        CommentAction.where(comment_id: @pending.id).update_all(column => value)
        assert_equal 1, @audit.differences.values.sum
        assert_equal 1, @audit.differences[CommentAction::COLUMNS.key(column)]
        assert_equal 1, @audit.reconcile!
        assert_all_copied
      end
    end

    test "a comment deleted during reconciliation is skipped" do
      ids = [ @pending.id, -1 ]
      @audit.stub(:drifted_ids, ids) { assert_equal 1, @audit.reconcile! }
    end

    test "verify fails until reconcile has run" do
      Rails.application.load_tasks unless Rake::Task.task_defined?("collavre:comment_actions:verify")
      out, = capture_io { assert_raises(SystemExit) { run_task("verify") } }
      assert_match(/missing=#{@legacy.size}/, out)
      out, = capture_io { run_task("reconcile") }
      assert_match(/Reconciled #{@legacy.size} rows/, out)
      out, = capture_io { run_task("verify") }
      assert_match(/missing=0/, out)
    end

    private

    def run_task(name) = Rake::Task["collavre:comment_actions:#{name}"].tap(&:reenable).invoke
  end
end
