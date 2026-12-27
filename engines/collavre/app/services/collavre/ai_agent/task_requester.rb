# frozen_string_literal: true

module Collavre
  module AiAgent
    # The person a task's questions go to: whoever the agent works for, else (a
    # cron, another agent or a merged turn started it) a person whose request led
    # to it, else the creative's owner. Only someone who can answer in the chat
    # qualifies; nil when there is nobody.
    class TaskRequester
      def self.resolve(task)
        new(task).resolve
      end

      def initialize(task)
        @task = task
        @creative = task.creative.effective_origin
      end

      def resolve
        principal = TaskWorkspaceUser.resolve(@task)
        return principal if answerable?(principal)

        users = User.where(id: fallback_ids).index_by(&:id)
        fallback_ids.lazy.map { |id| users[id] }.find { |user| answerable?(user) }
      end

      private

      def fallback_ids
        @fallback_ids ||= [ @task.trigger_event_payload&.dig("comment", "user_id"),
                            *@task.usage_attribution["requester_ids"], @creative.user_id ].compact.uniq
      end

      def answerable?(user)
        user.present? && !user.ai_user? && @creative.has_permission?(user, :feedback)
      end
    end
  end
end
