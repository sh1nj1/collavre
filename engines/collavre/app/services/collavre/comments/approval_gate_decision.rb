# frozen_string_literal: true

module Collavre
  module Comments
    class ApprovalGateDecision
      class InvalidDecision < StandardError; end

      def initialize(comment, user, request_id: nil)
        @request_id = request_id
        @comment, @user = comment, user
      end

      def call(decision, reason: nil)
        raise ArgumentError unless %w[approved denied cancelled].include?(decision)
        if decision == "cancelled" && external_request?
          return cancel_external_request(reason)
        end

        payload = @comment.approval_gate_action
        fail_with(:approve_invalid_format) unless payload
        if payload["mode"] == "async"
          return AsyncApprovalDecision.new(@comment, @user, request_id: @request_id).call(decision, reason: reason)
        end
        task = Task.find_by(id: payload["task_id"])
        fail_with(:approve_task_not_pending) unless task

        task.with_lock do
          @comment.with_lock do
            validate!(task, payload)
            if decision == "cancelled"
              record_cancellation(payload, reason)
              task.update!(status: "cancelled", pending_tool_call: nil)
              ActiveRecord.after_all_transactions_commit { task.release_cancelled_gate }
            else
              record_decision(task, payload, decision, reason)
            end
          end
        end
      end

      private

      def record_decision(task, payload, decision, reason)
        result = { decision: decision, reason: reason.to_s.strip.presence, decided_by: @user.id }
        @comment.update!(action: payload.merge("decision" => result).to_json,
          action_executed_at: Time.current, action_executed_by: @user)
        task.update!(pending_tool_call: task.pending_tool_call.merge("decision" => result))
        ApprovalGateResumeJob.perform_later(task.id, payload["tool_call_id"])
      end

      def external_request?
        @comment.claude_channel_approval_request? || @comment.approval_gate_action&.dig("mode") == "async"
      end

      # External turns can finish independently. Never write a replayable
      # decision or change the originating task when closing their request.
      def cancel_external_request(reason)
        @comment.with_lock do
          fail_with(:approve_invalid_format) unless external_request?
          payload = JSON.parse(@comment.action)
          validate_comment!
          fail_with(:approve_already_executed) if payload["decision"]
          record_cancellation(payload, reason)
        end
      end

      def record_cancellation(payload, reason)
        payload = payload.merge("cancelled" => true, "reason" => reason.to_s.strip.presence)
        @comment.update!(action: payload.to_json, action_executed_at: Time.current, action_executed_by: @user)
      end

      def validate_request!
        return unless @comment.request_key
        fail_with(:approve_task_superseded) unless @request_id.present? && @comment.approval_gate_action["request_id"] == @request_id
      end

      def validate_comment!
        validate_request!
        fail_with(:approve_not_allowed) unless @comment.approval_status(@user) == :ok
        Tools::TopicAuthorizer.authorize_creative!(@comment.creative, :read, user: @user)
        fail_with(:approve_already_executed) if @comment.action_executed_at.present?
      end

      def validate!(task, payload)
        validate_comment!
        fail_with(:approve_task_superseded) unless @comment.approval_gate_action == payload
        fail_with(:approve_task_not_pending) unless task.pending_approval?
        pending = task.pending_tool_call
        unless Task.approval_gate_kind?(pending) && pending["tool_call_id"] == payload["tool_call_id"] &&
            task.agent_id == @comment.user_id && task.creative_id == @comment.creative_id && task.topic_id == @comment.topic_id
          fail_with(:approve_task_superseded)
        end
        fail_with(:approve_already_executed) if pending["decision"]
      end

      def fail_with(key)
        raise InvalidDecision, I18n.t("collavre.comments.#{key}")
      end
    end
  end
end
