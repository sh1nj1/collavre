# frozen_string_literal: true

module Collavre
  module Quota
    class Reroute
      def self.supported?(task)
        payload = task.trigger_event_payload || {}
        task.trigger_event_name == "comment_created" && !task.workflow? && !payload.dig("comment", "from_ai") &&
          payload["merged_comment_ids"].blank? && payload.dig("comment", "keep_loop_generation").blank? &&
          !Orchestration::RuleTurnAdmission.turn?(payload) && payload.dig("chat", "mentioned_users").blank? &&
          payload.dig("chat", "mentioned_user").blank?
      end

      # The agent that took the request over, once #call returns :accepted.
      attr_reader :agent

      def initialize(task)
        @task = task
      end

      def call
        return :conflict unless eligible?

        comment = Comment.find_by(id: @task.trigger_comment_id, creative_id: @task.creative_id,
                                  topic_id: @task.topic_id, private: false)
        return :conflict unless comment&.user && !comment.user.ai_user?
        return :conflict if comment.review_message? || comment.content != @task.trigger_event_payload.dig("comment", "content")
        return :forbidden unless comment.creative.has_permission?(comment.user, :feedback)

        payload = comment.dispatch_payload
        selection = Orchestration::AgentOrchestrator.prepare_selection(
          "comment_created", payload, candidate_filter: method(:alternatives)
        )
        return :conflict if selection.workflow_rule || selection.agents.empty?

        replace(comment, payload, selection)
      end

      private

      def eligible?
        @task.suspended? && @task.suspend_reason == "quota" && self.class.supported?(@task)
      end

      def alternatives(candidates)
        attempted = Task.where(trigger_comment_id: @task.trigger_comment_id).pluck(:agent_id)
        Orchestration::CandidateFilter.new.call(candidates.reject { |agent| attempted.include?(agent.id) }).kept
      end

      def available?(agent, payload)
        alternatives([ agent ]).any? && Orchestration::Matcher.permits_creative_access?(payload, agent) &&
          Orchestration::Matcher.permits_assignment?(payload, agent)
      end

      # Judge outside the lock. Compete with Stop, recheck and scheduled resume
      # only when publishing the replacement, rolling back a rejected dispatch.
      def replace(comment, payload, selection)
        agent = selection.agents.first
        version = @task.updated_at
        @task.with_lock(requires_new: true) do
          next :conflict unless eligible? && @task.updated_at == version
          next :conflict unless Comment.where(private: false).find_by(id: comment.id)&.dispatch_payload == payload
          next :conflict unless available?(agent.reload, payload)

          @task.update!(status: "cancelled")
          payload["resume_context"] = @task.trigger_event_payload["resume_context"]
          agents = SystemEvents::Dispatcher.dispatch(
            "comment_created", payload, selection: selection, selected_agents: [ agent ], require_enqueue_ack: true
          )
          raise ActiveRecord::Rollback if agents.empty?

          @agent = agent
          :accepted
        end || :conflict
      rescue ActiveJob::EnqueueError
        :service_unavailable
      end
    end
  end
end
