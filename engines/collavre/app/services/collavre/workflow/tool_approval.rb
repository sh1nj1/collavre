# frozen_string_literal: true

module Collavre
  module Workflow
    module ToolApproval
      def self.valid_arguments?(arguments)
        return false unless arguments.keys.difference(%w[question approver_user_id]).empty?
        return false unless arguments["question"].is_a?(String) && arguments["question"].present?

        id = arguments["approver_user_id"]
        id.nil? || (id.is_a?(Integer) && id.positive?) || (id.is_a?(String) && id.present?)
      end

      def self.request!(task, arguments, generation)
        AgentToolPermission.authorize_call!("approval_request", agent: task.agent)
        question = arguments.fetch("question")
        recipient = arguments["approver_user_id"] || task.workflow_execution.context["approval_recipient"]
        approver = Tools::ApprovalRequestService.approver!(task, question, recipient)
        call = { id: "workflow_#{SecureRandom.uuid}", name: "approval_request", arguments: arguments }
        error = ApprovalGatePendingError.new(tool_call: call, task: task, question: question, approver: approver, messages: [])
        task.with_lock do
          RoutedTool.verify_attempt!(task, generation)
          # Serialize gate creation with detach on the original channel, even
          # when the workflow delivers its request to a different topic.
          context = task.workflow_execution.context
          if context["source_channel_id"] && !source_active?(context)
            task.cancel_if_active!(workflow_stop_reason: "scope_changed")
            next
          end

          AiAgent::ApprovalGateHandler.new(task: task, agent: task.agent, context: task.trigger_event_payload,
            creative: task.creative).handle(error)
        end
        raise CancelledError if task.cancelled?
        raise error
      end

      def self.source_active?(context)
        Channel.active.not_dismissed.lock.find_by(id: context["source_channel_id"], topic_id: context.dig("topic", "id")).present?
      end

      # No provider conversation exists yet. Atomically start the normal first
      # turn with the decision, preserving screening and subsequent native gates.
      def self.consume!(task, attributes)
        pending = task.pending_tool_call
        return unless pending["tool_call_id"].to_s.start_with?("workflow_") && pending["decision"]
        return unless RoutedTool.handles?(task)

        attributes[:trigger_event_payload]["workflow_decision"] = pending["decision"].merge("question" => pending.dig("arguments", "question"))
        task.task_actions.create!(action_type: "workflow_decision", status: "done", payload: pending["decision"])
        attributes[:pending_tool_call] = nil
      end
    end
  end
end
