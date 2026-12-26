# frozen_string_literal: true

module Collavre
  class AiClient
    module ApprovalGate
      # RubyLLM ignores before_tool_call return values. Unwind just this call
      # so the model receives a normal tool result without running the tool.
      module ValidationResult
        private

        def execute_tool_with_callbacks(tool_call)
          catch(:invalid_tool_arguments) { super }
        end
      end

      private

      def prepare_gate_conversation(contents, tools)
        start_usage_tracking
        @conversation = build_conversation(tools)
        install_usage_tracking(@conversation)
        install_cli_tool_events(@conversation)
        add_messages(@conversation, contents) unless restore_approval_gate || restore_tool_approval(contents)
      end

      def install_tool_boundary(chat)
        chat.extend(ValidationResult)
        chat.before_tool_call do |tool_call|
          # Cancellation ahead of the approval gate: a turn that already
          # reached a terminal status or its deadline must end, not park
          # itself as pending approval for a tool it will never run. Force this
          # boundary through the lifecycle throttle: the first tool call can
          # arrive during the manager's initial one-second quiet period.
          @before_tool_call&.call(true)
          AgentToolPermission.authorize_call!(tool_call.name, tool_call.arguments,
            agent: context[:task]&.agent || context[:user] || AgentToolPermission.current_agent)
          check_tool_approval!(tool_call)
          start_tool_usage(tool_call)
        end
        # Registered before build_conversation's boundary refresh, which can raise on deadline.
        chat.after_tool_result { |result| finish_tool_usage(!ToolUsage.failed_result?(result)) }
      end

      def check_approval_gate!(tool_call)
        args = approval_gate_arguments(tool_call)
        return unless args

        task = context&.dig(:task)
        approver = gate_approver(task, args)
        return unless approver
        check_request_version!(task, args, approver, tool_call.id)
        raise ApprovalGatePendingError.new(
          tool_call: tool_call, task: task, question: args["question"], approver: approver,
          messages: AiAgent::ApprovalConversation.dump(@conversation.messages)
        )
      end

      def check_request_version!(task, args, approver, tool_call_id)
        if Workflow::ApprovalRequest.recipient_id(task)
          execution = task.workflow_execution
          unless Workflow::ApprovalRequest.current?(execution)
            throw :invalid_tool_arguments, { error: I18n.t("collavre.comments.approve_task_superseded") }
          end
          gate = task.creative.comments.find_by(request_key: execution.context["approval_key"])
          return unless gate && !gate.approval_gate_action["invalidated_at"]
          return if Comments::RequestComment.follow_up?(gate, task, tool_call_id)
        else
          return unless existing_direct_request?(task, args, approver)
        end

        throw :invalid_tool_arguments, { status: "duplicate", instruction: I18n.t("collavre.approval_gate.duplicate") }
      rescue ArgumentError => e
        throw :invalid_tool_arguments, { error: e.message }
      end

      def existing_direct_request?(task, args, approver)
        key, version = args.values_at("request_key", "request_version")
        return if key.nil? && version.nil?

        Comments::RequestComment.direct(task, key, version, approver: approver, content: args["question"])
      end

      def gate_approver(task, args)
        Tools::ApprovalRequestService.approver!(task, args["question"], args["approver_user_id"])
      rescue ArgumentError
        # Let the tool return validation errors so the model can correct its call.
        nil
      end

      def approval_gate_arguments(tool_call)
        args = tool_call.arguments.to_h.stringify_keys
        return args if tool_call.name == "approval_request"
        return unless tool_call.name == "meta_tool" && args["action"] == "run"
        return unless args["tool_name"] == "approval_request"

        (args["arguments"] || {}).stringify_keys
      end

      def restore_tool_approval(contents)
        pending = context&.dig(:task)&.pending_tool_call
        return false unless pending&.dig("approved") && pending.key?("result")

        if pending["messages"].present?
          restore_snapshot(pending)
        else
          # Approvals paused before snapshots were introduced still resume with
          # their stored result, never with permission to execute another call.
          add_messages(@conversation, contents)
          call = RubyLLM::ToolCall.new(id: pending.fetch("tool_call_id"),
            name: pending.fetch("tool_name"), arguments: pending.fetch("arguments", {}))
          @conversation.add_message(role: :assistant, content: nil, tool_calls: { call.id => call })
          @conversation.add_message(role: :tool, tool_call_id: call.id, content: pending["result"].to_json)
        end
        true
      end

      def restore_approval_gate
        pending = context&.dig(:task)&.pending_tool_call
        return false unless pending&.dig("kind") == "approval_gate"
        raise CancelledError unless pending["decision"]

        restore_snapshot(pending)
        true
      end

      # A snapshot replays the conversation up to the approval, so a turn
      # suspended after that point (a gateway restart, a quota stop) would not
      # otherwise learn what its interrupted attempt went on to do.
      def restore_snapshot(pending)
        AiAgent::ApprovalConversation.restore(@conversation, pending)
        note = resumed_after_snapshot_note(pending)
        @conversation.add_message(role: :user, content: note) if note
      end

      def resumed_after_snapshot_note(pending)
        task = context&.dig(:task)
        return unless task&.suspended_at && pending["requested_at"].present?
        return unless task.suspended_at > Time.iso8601(pending["requested_at"])

        Orchestration::ResumeContext.render(task.trigger_event_payload)
      end
    end
  end
end
