# frozen_string_literal: true

module Collavre
  module Tools
    class ApprovalRequestService
      extend T::Sig
      extend ToolMeta

      tool_name "approval_request"
      tool_description "Pause the current native Collavre agent turn for a human decision. " \
        "Provide a concrete question and optionally a human approver ID (defaults to the triggering comment author). " \
        "The original call receives approved or denied, reason, and decided_by after the person responds. " \
        "Denial is a normal result; reconsider the plan instead of performing the denied action. No automatic expiration. " \
        "For Codex CLI turns, pass task_id from the prompt: end the turn on pending or duplicate. Only the original task will receive the decision. " \
        "Available through native agent tools or meta_tool run; unassociated external MCP sessions are not supported " \
        "(a Claude Channel session asks through its own plugin's approval_request tool instead)."
      tool_param :question, description: "The concrete question for the human approver. Markdown supported."
      tool_param :approver_user_id, description: "Human approver with access to this creative.", required: false

      tool_param :request_key, description: "Stable operation and target across tasks. Match workflow request_id. " \
        "For squash merge use github:<lowercase owner/repo>:pr:<number>:squash_merge.", required: false
      tool_param :request_version, description: "Immutable target revision matching workflow version_id (full HEAD SHA for merge). Defaults to question digest.", required: false
      tool_param :task_id, description: "Current Codex CLI task ID supplied by Collavre in the prompt.", required: false

      def self.requires_approval?
        false
      end

      sig do
        params(question: String, approver_user_id: T.nilable(Integer), task_id: T.nilable(Integer),
          request_key: T.nilable(String), request_version: T.nilable(String)).returns(T::Hash[Symbol, T.untyped])
      end
      def call(question:, approver_user_id: nil, task_id: nil, request_key: nil, request_version: nil)
        if Current.agent_turn.nil? && task_id
          return AsyncApprovalRequest.new.call(task_id: task_id, question: question, approver_user_id: approver_user_id,
            request_key: request_key, request_version: request_version)
        end
        self.class.approver!(Current.agent_turn&.dig(:task), question, approver_user_id)
        # Valid native calls are intercepted before execution. Other callers
        # have no resumable conversation, even if they carry an agent context.
        { error: I18n.t("collavre.approval_gate.native_required") }
      rescue ArgumentError, PermissionDeniedError => e
        { error: e.message }
      end

      def self.approver!(task, question, approver_user_id)
        raise ArgumentError, I18n.t("collavre.approval_gate.question_required") if question.blank?
        raise ArgumentError, I18n.t("collavre.approval_gate.native_required") unless task&.running?

        approver = User.find_by(id: approver_id(task, approver_user_id))
        creative = task.creative&.effective_origin
        unless approver && !approver.ai_user? && creative &&
            (creative.user == approver || creative.has_permission?(approver, :read))
          raise ArgumentError, I18n.t("collavre.approval_gate.invalid_approver")
        end
        approver
      end

      # A workflow request is scoped to its configured recipient, so that is both
      # the default and the only approver its task may name.
      def self.approver_id(task, requested)
        recipient = Workflow::ApprovalRequest.recipient_id(task)
        return requested || task.trigger_event_payload&.dig("comment", "user_id") unless recipient

        recipient if requested.nil? || requested.to_i == recipient
      end
      private_class_method :approver_id
    end
  end
end
