# frozen_string_literal: true

module Collavre
  class Task
    module ApprovalGateCleanup
      extend ActiveSupport::Concern

      included do
        after_update_commit :settle_closed_gate, if: :saved_change_to_status?
        before_update :clear_terminal_approval
      end

      def release_cancelled_gate
        Orchestration::ResourceTracker.for(agent).release!(id) if agent
        Orchestration::AgentOrchestrator.dequeue_next_for_topic(topic_id, creative_id)
      end

      private

      def settle_closed_gate
        return unless status.in?(%w[done failed cancelled escalated])
        return unless status_before_last_save == "pending_approval" || Task.approval_gate_kind?(pending_tool_call_before_last_save)

        InboxAttention.resolve_for_closed_gate(self)
      end

      def clear_terminal_approval
        return unless status.in?(%w[done failed cancelled escalated])
        return unless Task.approval_gate_kind?(pending_tool_call) || pending_tool_call&.key?("messages")

        # Keep recovery data until the terminal state is committed atomically.
        self.pending_tool_call = nil
      end
    end
  end
end
