# frozen_string_literal: true

module Collavre
  module AiAgent
    class ApprovalGateHandler < ApprovalHandler
      def handle(error, summary: nil)
        serialize_request do
          @task.with_lock do
            validate_attempt!(error)
            super
          end
        end
      end

      private

      # A refresh holds the topic before locking this task, so a keyed request
      # must not reach for the topic with the task already locked.
      def serialize_request(&)
        return yield unless Workflow::ApprovalRequest.recipient_id(@task)

        Topic.find(@task.topic_id).with_lock(&)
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
        Comments::RequestComment.create!(@task,
          creative: @creative, topic_id: @task.topic_id,
          user: @agent, approver: error.approver, private: false,
          content: error.question,
          action: { action: "approval_gate", task_id: @task.id, tool_call_id: error.tool_call_id }.to_json
        )
      end
    end
  end
end
