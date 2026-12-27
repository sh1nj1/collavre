# frozen_string_literal: true

module Collavre
  module InboxNotices
    # Whether a person asked for the work an agent turn did. A turn that
    # continues after a delegation or an approval, or as the next step of a
    # loop, counts as the turn it continues, so its answer keeps the origin of
    # the first request.
    module PersonRequest
      # Set by TurnContinuation: the finished turn this one carries on.
      CONTINUED_TASK_KEY = "continued_task_id"

      # Messages shown under a person's name that the person did not write.
      WRITTEN_BY_OTHERS = %w[mcp_user_token cron workflow_start].freeze
      # Posted by a loop after its previous turn, the authorship's source task.
      LOOP_STEPS = %w[loop_continue loop_retry loop_verification_failed].freeze

      module_function

      def started?(task)
        seen = {}
        pending = [ task ].compact
        while (current = pending.shift)
          next if seen[current.id]

          seen[current.id] = true
          comments = Comment.where(id: instruction_ids(current)).includes(:user, :authorship).to_a
          return true if comments.any? { |comment| written_by_person?(comment) }

          pending.concat(continued_tasks(current, comments))
        end
        false
      end

      def instruction_ids(task)
        payload = task.trigger_event_payload || {}
        [ task.trigger_comment_id, payload.dig("comment", "id"), *payload[Orchestration::TaskCoalescer::PAYLOAD_KEY] ].compact.map(&:to_i).uniq
      end

      def written_by_person?(comment)
        comment.user && !comment.user.ai_user? && !Channel.bot?(comment.user) &&
          (WRITTEN_BY_OTHERS + LOOP_STEPS).exclude?(comment.authorship&.source)
      end

      # A continuation folded into a later turn survives only as its notice
      # among the merged comments, so its own task is looked up by that notice.
      def continued_tasks(task, comments)
        folded = Task.where(trigger_comment_id: comments.map(&:id)).to_a
        ids = [ task, *folded ].filter_map { |turn| turn.trigger_event_payload&.dig(CONTINUED_TASK_KEY) }
        loop_steps = comments.filter_map(&:authorship).select { |authorship| LOOP_STEPS.include?(authorship.source) }
        Task.where(id: ids + loop_steps.filter_map(&:source_task_id)).to_a
      end
    end
  end
end
