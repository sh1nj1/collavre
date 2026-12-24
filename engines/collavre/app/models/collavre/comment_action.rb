# frozen_string_literal: true

module Collavre
  # Execution and recovery state of the action a comment carries: its payload,
  # who executed it and when, and whether an asynchronous continuation is still
  # owed. The same state remains on comments until the new reads have proven
  # stable; Comment::ActionState writes both and picks the side that is read.
  # See docs/comment_actions.md.
  class CommentAction < ApplicationRecord
    self.table_name = "comment_actions"

    # Column on comments => column here.
    COLUMNS = {
      action: :payload,
      action_executed_at: :executed_at,
      action_executed_by_id: :executed_by_id,
      async_approval_recovery_pending: :recovery_pending,
      async_approval_task_id: :approval_task_id
    }.freeze

    belongs_to :comment, class_name: "Collavre::Comment", inverse_of: :comment_action
    belongs_to :executed_by, class_name: Collavre.configuration.user_class_name, optional: true

    # Off by default: comments stay the source of reads until the backfill has
    # been compared. Turning it off again is the rollback, and needs no data
    # change because both sides are always written.
    def self.read_enabled?
      ActiveModel::Type::Boolean.new.cast(ENV["COMMENT_ACTIONS_READ_ENABLED"].presence) || false
    end

    # Copies the state stored on the comment row. The caller must hold that
    # row's lock, by having updated it or by with_lock, so the copy cannot
    # overwrite a newer decision. Values are read back from the database: the
    # record in memory may be stale for the columns it did not change.
    def self.copy_from_comment!(comment_id)
      values = uncached { Comment.unscoped.where(id: comment_id).pick(*COLUMNS.keys) }
      return unless values

      upsert(COLUMNS.values.zip(values).to_h.merge(comment_id: comment_id), unique_by: :comment_id)
    end
  end
end
