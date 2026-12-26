# frozen_string_literal: true

module Collavre
  module AiAgent
    class ApprovalGateHandler < ApprovalHandler
      def handle(error, summary: nil)
        args = error.tool_arguments.deep_stringify_keys
        args = args.fetch("arguments", {}) if error.tool_name == "meta_tool"
        @request_key, @request_version = args.values_at("request_key", "request_version")
        @card = nil
        result = Comments::RequestComment.serialize(@task, @request_key) do
          validate_attempt!(error)
          if @request_key
            @card = claim_gate(error)
            if @card == :duplicate || @card.approval_gate_action["task_id"] != @task.id
              @task.cancel_if_active!
              next
            end
          end
          super
        end
        raise CancelledError if @task.cancelled?
        result
      end

      private

      # A workflow may have taken ownership since tool validation.
      def claim_gate(error)
        build_gate(error)
      rescue Comments::RequestComment::Superseded
        :duplicate
      end

      def validate_attempt!(_error)
        raise CancelledError unless @task.running?
      end

      def update_task(error)
        @task.update!(status: "pending_approval", pending_tool_call: {
          kind: "approval_gate", tool_name: error.tool_name, tool_call_id: error.tool_call_id,
          arguments: error.tool_arguments, messages: error.messages,
          requested_at: Time.current.iso8601
        })
      end

      def create_approval_comment(error, summary: nil)
        @card || build_gate(error)
      end

      def build_gate(error)
        Comments::RequestComment.create!(@task, request_key: @request_key, request_version: @request_version,
          creative: @creative, topic_id: @task.topic_id,
          user: @agent, approver: error.approver, private: false,
          content: error.question,
          action: { action: "approval_gate", task_id: @task.id, tool_call_id: error.tool_call_id }.to_json
        )
      end
    end
  end
end
