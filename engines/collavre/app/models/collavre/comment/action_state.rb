# frozen_string_literal: true

module Collavre
  class Comment < ApplicationRecord
    # The single door to a comment's action state while it is stored twice.
    #
    # Writes go to the comments columns and are copied to comment_actions inside
    # the same save, so both commit or neither does, under the comment row lock
    # that save already takes. Reads come from one side only, chosen by
    # CommentAction.read_enabled?, for instances and queries alike. Query action
    # state through the scopes below, never through the columns directly.
    module ActionState
      extend ActiveSupport::Concern

      included do
        has_one :comment_action, class_name: "Collavre::CommentAction", inverse_of: :comment
        after_save :copy_action_state, if: :saved_change_to_action_state?

        scope :with_approval_action, -> {
          filter_action_state { |rows, column| rows.where.not(column[:action] => [ nil, "" ]) }
        }
        scope :action_undecided, -> {
          filter_action_state { |rows, column| rows.where(column[:action_executed_at] => nil) }
        }
        scope :action_decided, -> {
          filter_action_state { |rows, column| rows.where.not(column[:action_executed_at] => nil) }
        }
        scope :async_recovery_pending, -> {
          filter_action_state { |rows, column| rows.where(column[:async_approval_recovery_pending] => true) }
        }
        scope :for_async_approval_task, ->(task_id) {
          filter_action_state { |rows, column| rows.where(column[:async_approval_task_id] => task_id) }
        }
        # Coarse prefilter: callers still match the parsed payload exactly.
        scope :action_mentioning, ->(texts) {
          filter_action_state do |rows, column|
            payload = rows.arel_table[column[:action]]
            rows.where(texts.map { |text| payload.matches("%#{sanitize_sql_like(text)}%", "\\") }.reduce(:or))
          end
        }
      end

      class_methods do
        # Applies the block's condition to whichever table is being read. Only
        # for conditions a comment without action state may fail to match.
        def filter_action_state
          return yield(all, ->(name) { name }) unless CommentAction.read_enabled?

          where(id: yield(CommentAction.all, CommentAction::COLUMNS).select(:comment_id))
        end
      end

      def action = read_action_state(:action)
      def action_executed_at = read_action_state(:action_executed_at)
      def action_executed_by_id = read_action_state(:action_executed_by_id)
      def async_approval_task_id = read_action_state(:async_approval_task_id)
      def async_approval_recovery_pending = read_action_state(:async_approval_recovery_pending) || false
      def async_approval_recovery_pending? = async_approval_recovery_pending

      def action_executed_by
        read_from_comment_action?(:action_executed_by_id) ? comment_action&.executed_by : super
      end

      # Whether a decision was recorded on either side. Deciding twice is worse
      # than refusing once, so the guards ask this instead of the side being
      # read: a release without the copy may have decided the comment meanwhile.
      # Call it while holding the comment lock.
      def action_decided?
        self[:action_executed_at].present? || comment_action&.executed_at.present?
      end

      private

      def read_action_state(name)
        return self[name] unless read_from_comment_action?(name)

        comment_action&.public_send(CommentAction::COLUMNS.fetch(name))
      end

      # An unsaved assignment, and a row that is not in the database (yet, or
      # any more), exist only on the comment.
      def read_from_comment_action?(name)
        CommentAction.read_enabled? && persisted? && !will_save_change_to_attribute?(name)
      end

      def saved_change_to_action_state?
        CommentAction::COLUMNS.each_key.any? { |name| saved_change_to_attribute?(name) }
      end

      def copy_action_state
        CommentAction.copy_from_comment!(id)
        association(:comment_action).reset
      end

      # Picks up a payload another process committed since this record loaded.
      def refresh_action
        association(:comment_action).reset
        self.action =
          if CommentAction.read_enabled?
            CommentAction.where(comment_id: id).pick(:payload)
          else
            self.class.where(id: id).pick(:action)
          end
      end
    end
  end
end
