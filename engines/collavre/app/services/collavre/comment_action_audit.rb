# frozen_string_literal: true

module Collavre
  # Compares the action state on comments with its copy in comment_actions, and
  # repairs the copy. Run it before switching reads, and again after any period
  # in which a release that only writes comments was serving.
  class CommentActionAudit
    BATCH_SIZE = 500

    # Rows that differ, counted per column. All zero means both sides agree.
    def differences
      CommentAction::COLUMNS.transform_values { |column| compared.where(differs(column)).count }
        .merge(missing: missing.count)
    end

    # What each side would answer for the lists that drive work.
    def totals
      {
        comments: totals_for(Comment.unscoped, ->(name) { name }),
        comment_actions: totals_for(CommentAction.unscoped, CommentAction::COLUMNS)
      }
    end

    def consistent? = differences.values.all?(&:zero?)

    # Copies comments over every differing row. Nothing is executed or enqueued.
    def reconcile!
      drifted_ids.each_slice(BATCH_SIZE).sum do |ids|
        ids.count { |id| copy(id) }
      end
    end

    private

    def drifted_ids
      any_difference = CommentAction::COLUMNS.values.map { |column| differs(column) }.reduce(:or)
      (missing.ids + compared.where(any_difference).ids).sort
    end

    def copy(id)
      Comment.transaction do
        next unless Comment.unscoped.lock.where(id: id).pick(:id)

        CommentAction.copy_from_comment!(id)
        true
      end
    end

    def compared = Comment.unscoped.joins(:comment_action)

    def missing
      comments = Comment.arel_table
      state = CommentAction::COLUMNS.keys.map do |name|
        name == :async_approval_recovery_pending ? comments[name].eq(true) : comments[name].not_eq(nil)
      end
      Comment.unscoped.where.missing(:comment_action).where(state.reduce(:or))
    end

    def differs(column)
      Comment.arel_table[CommentAction::COLUMNS.key(column)].is_distinct_from(CommentAction.arel_table[column])
    end

    def totals_for(rows, column)
      surfaces = rows.where.not(column[:action] => [ nil, "" ])
      {
        undecided: surfaces.where(column[:action_executed_at] => nil).count,
        executed: rows.where.not(column[:action_executed_at] => nil).count,
        recovery_pending: rows.where(column[:async_approval_recovery_pending] => true).count
      }
    end
  end
end
