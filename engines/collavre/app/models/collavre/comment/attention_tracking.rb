# frozen_string_literal: true

module Collavre
  class Comment < ApplicationRecord
    # Keeps InboxAttention rows in step with the comment they point at: a
    # decided approval and an answer from the recipient both settle them.
    module AttentionTracking
      extend ActiveSupport::Concern

      included do
        has_one :inbox_attention, class_name: "Collavre::InboxAttention", foreign_key: :inbox_comment_id,
          inverse_of: :inbox_comment, dependent: :destroy
        # Destroy before the source FK cascades so recipients get the updated badges.
        has_many :sourced_inbox_attentions, class_name: "Collavre::InboxAttention", foreign_key: :source_comment_id,
          inverse_of: :source_comment, dependent: :destroy
        after_update_commit :resolve_decided_attentions, if: :decision_recorded?
        after_create_commit :resolve_answered_attentions, if: :human_authored?
      end

      # How a decided approval reads in the attention history.
      def attention_decision
        return "invalidated" if approval_gate_action&.dig("invalidated_at")
        return "cancelled" if approval_gate_action&.dig("cancelled") || claude_channel_permission_action&.dig("cancelled")

        denied = approval_gate_denied? || claude_channel_permission_denied?
        denied ? "denied" : "approved"
      end

      private

      def decision_recorded?
        saved_change_to_action_executed_at? && action_executed_at.present?
      end

      def human_authored?
        user.present? && !user.ai_user?
      end

      def resolve_decided_attentions
        guard_attention_update { InboxAttention.resolve_for_decision(self) }
      end

      def resolve_answered_attentions
        guard_attention_update { InboxAttention.resolve_for_reply(self) }
      end

      # Attention bookkeeping never fails the message it follows.
      def guard_attention_update
        yield
      rescue StandardError => e
        Rails.logger.error("[InboxAttention] auto-resolve failed for comment #{id}: #{e.class} #{e.message}")
      end
    end
  end
end
