# frozen_string_literal: true

module Collavre
  module Orchestration
    # Comments an agent will answer in a waiting turn of their own: workflow
    # instructions, keep and rule loop turns, and review requests. Another turn
    # that reads one as history may act on it first, and then it is done twice.
    # Ordinary waiting messages are not reserved: they are conversation, and
    # TaskCoalescer may fold them into the current turn.
    module ReservedComments
      # Suspended turns resume later and still own their comment.
      WAITING_STATUSES = %w[queued pending suspended].freeze

      def self.ids_for(agent:, creative_id:, topic_id:, except_task: nil)
        waiting = Task.where(agent_id: agent.id, creative_id: creative_id, topic_id: topic_id, status: WAITING_STATUSES)
          .where.not(id: except_task&.id)
        ids = waiting.select { |task| reserves_trigger?(task) }.map { |task| anchor_id(task.trigger_event_payload) }

        (ids + undelivered_instruction_ids(agent, creative_id)).compact.uniq
      end

      # A continuation carries on a turn whose comment was already read.
      def self.reserves_trigger?(task)
        !task.trigger_event_name.in?(KeepLoop::CONTINUATION_EVENTS) && TaskCoalescer.independent_trigger?(task)
      end
      private_class_method :reserves_trigger?

      # The instruction is posted in the admission transaction, before the
      # outbox creates the task that answers it.
      def self.undelivered_instruction_ids(agent, creative_id)
        Workflow::Outbox.unfinished.where(agent_id: agent.id).joins(execution: :chain)
          .where(workflow_chains: { creative_id: creative_id }).pluck(:context).map { |context| anchor_id(context) }
      end
      private_class_method :undelivered_instruction_ids

      def self.anchor_id(payload)
        payload&.dig("comment", "id")&.to_i
      end
      private_class_method :anchor_id
    end
  end
end
