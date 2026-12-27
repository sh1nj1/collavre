# frozen_string_literal: true

module Collavre
  module InboxNotices
    # Whether a person asked for the work an agent turn did. A turn that
    # continues after a delegation or an approval counts as the turn it
    # continues, so its answer keeps the origin of the first request.
    module PersonRequest
      # Set by TurnContinuation: the finished turn this one carries on.
      CONTINUED_TASK_KEY = "continued_task_id"

      # Messages shown under a person's name that the person did not write.
      WRITTEN_BY_OTHERS = %w[mcp_user_token cron].freeze

      module_function

      def started?(task)
        seen = {}
        pending = [ task ].compact
        while (current = pending.shift)
          next if seen[current.id]

          seen[current.id] = true
          comment_ids = instruction_ids(current)
          return true if written_by_person?(comment_ids)

          pending.concat(continued_tasks(current, comment_ids))
        end
        false
      end

      def instruction_ids(task)
        payload = task.trigger_event_payload || {}
        [ task.trigger_comment_id, payload.dig("comment", "id"), *payload[Orchestration::TaskCoalescer::PAYLOAD_KEY] ].compact.map(&:to_i).uniq
      end

      def written_by_person?(comment_ids)
        Comment.where(id: comment_ids).includes(:user, :authorship).any? do |comment|
          comment.user && !comment.user.ai_user? && !Channel.bot?(comment.user) &&
            WRITTEN_BY_OTHERS.exclude?(comment.authorship&.source)
        end
      end

      # A continuation folded into a later turn survives only as its notice
      # among the merged comments, so its own task is looked up by that notice.
      def continued_tasks(task, comment_ids)
        folded = Task.where(trigger_comment_id: comment_ids).to_a
        ids = [ task, *folded ].filter_map { |turn| turn.trigger_event_payload&.dig(CONTINUED_TASK_KEY) }
        Task.where(id: ids).to_a
      end
    end
  end
end
