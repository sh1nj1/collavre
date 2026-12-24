# Copies the action state already stored on comments. It only copies: no action
# is executed and no continuation is enqueued. Rows that kept just an execution
# record or recovery data are included. Safe to run again.
class BackfillCommentActions < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  BATCH_SIZE = 500

  class MigrationComment < ActiveRecord::Base
    self.table_name = "comments"
    self.inheritance_column = nil
  end

  class MigrationCommentAction < ActiveRecord::Base
    self.table_name = "comment_actions"
  end

  def up
    [ MigrationComment, MigrationCommentAction ].each(&:reset_column_information)

    comments = MigrationComment.arel_table
    with_state = comments[:action].not_eq(nil)
      .or(comments[:action_executed_at].not_eq(nil))
      .or(comments[:action_executed_by_id].not_eq(nil))
      .or(comments[:async_approval_task_id].not_eq(nil))
      .or(comments[:async_approval_recovery_pending].eq(true))

    MigrationComment.where(with_state).in_batches(of: BATCH_SIZE) do |batch|
      ids = batch.ids
      copied = copy(ids, "FOR UPDATE SKIP LOCKED")
      # Rows a request was holding are copied one at a time, waiting for each.
      (ids - copied).each { |id| copy([ id ], "FOR UPDATE") }
    end
  end

  def down
    # Dropping the table removes the copies; comments still hold the originals.
  end

  private

  # Copies the rows it can lock and returns their ids. A batch never waits for a
  # lock while holding others, so it cannot deadlock with a request that decides
  # or deletes several comments.
  def copy(ids, lock)
    MigrationComment.transaction do
      comments = MigrationComment.where(id: ids).lock(lock).to_a
      MigrationCommentAction.upsert_all(comments.map { |comment| state(comment) }, unique_by: :comment_id) if comments.any?
      comments.map(&:id)
    end
  end

  def state(comment)
    { comment_id: comment.id, payload: comment[:action], executed_at: comment.action_executed_at,
      executed_by_id: comment.action_executed_by_id, recovery_pending: comment.async_approval_recovery_pending,
      approval_task_id: comment.async_approval_task_id }
  end
end
