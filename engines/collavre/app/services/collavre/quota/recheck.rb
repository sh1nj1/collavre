# frozen_string_literal: true

module Collavre
  module Quota
    class Recheck
      COOLDOWN = 30.seconds

      # Elect the requested turn only while the agent is still waiting. Once
      # elected, normal admission and execution fencing own the attempt.
      def self.call(task)
        agent = task.agent
        return :conflict unless agent

        agent.with_lock(requires_new: true) do
          next :conflict unless Recovery.window_blocked?(agent) && agent.quota_retry_count.positive?
          next :too_many_requests if agent.quota_rechecked_at && agent.quota_rechecked_at > COOLDOWN.ago

          task.lock!
          next :conflict unless task.agent_id == agent.id && task.suspended? && task.suspend_reason == "quota"

          resume!(agent, task, Time.current)
        end || :service_unavailable
      end

      def self.resume!(agent, task, now)
        agent.update!(quota_probe_task_id: task.id, quota_probe_generation: nil, quota_rechecked_at: now,
                      quota_blocked_until: nil, quota_retry_exhausted: false)
        task.update!(resume_not_before: now)
        raise ActiveRecord::Rollback unless Orchestration::TaskResumer.resume!(task) == :resumed

        :accepted
      end
      private_class_method :resume!
    end
  end
end
