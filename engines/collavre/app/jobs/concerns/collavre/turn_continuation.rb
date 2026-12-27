# frozen_string_literal: true

module Collavre
  # Starting the turn that carries on a finished one, for a decision
  # (ApprovalContinuationJob) or an awaited answer (ResponseCallbackJob).
  module TurnContinuation
    private

    def start_continuation(task)
      ActiveRecord.after_all_transactions_commit do
        if task.queued?
          Orchestration::AgentOrchestrator.dequeue_next_for_topic(task.topic_id, task.creative_id)
        elsif task.pending?
          AiAgentJob.perform_later(task)
        end
      end
    end

    # @param notice [Comment] the message in the topic that announces the turn
    def create_continuation!(notice, origin, event_name, extra)
      context = notice.dispatch_payload.deep_stringify_keys
      context["chat"].merge!(SystemEvents::ContextBuilder.target_chat(origin.agent_id))
      context[Orchestration::TaskCoalescer::CONTINUED_AGENT_KEY] = origin.agent_id
      context[InboxNotices::PersonRequest::CONTINUED_TASK_KEY] = origin.id
      context["workspace_user_id"] = AiAgent::TaskWorkspaceUser.resolve(origin)&.id
      context.merge!(extra)
      continue_trigger_loop(notice.creative, origin, context)
      Task.create!(name: event_name.humanize, agent: origin.agent,
                   creative: notice.creative, topic_id: notice.topic_id, status: "queued",
                   trigger_event_name: event_name, trigger_event_payload: context)
    end

    # The continuation carries on the loop turn that asked for a decision or an
    # answer, so it inherits that turn's identity and owns its completion check.
    # A loop paused by that turn's BLOCKED reply resumes without waiting for
    # another comment.
    # Keep and rule loops (saved-agent loops) release or reconcile an abandoned
    # continuation; legacy drop loops leave the asking turn's own check in
    # charge. A rule loop has no generation, so only the comment identity is
    # handed over. A loop in verification
    # (or already stopped) belongs to its verifier, so it is left untouched.
    HANDOFF_STATES = %w[running awaiting_user].freeze
    RESUMABLE_SOURCES = %w[keep rule].freeze

    def continue_trigger_loop(creative, origin, context)
      LoopState.with_lock(creative, topic: origin.topic_id) do
        config = LoopState.read(creative, topic: origin.topic_id)
        next unless config && HANDOFF_STATES.include?(config["state"])
        next unless RESUMABLE_SOURCES.include?(config["source"]) && creative.trigger_loop_task?(origin)
        next unless config["trigger_topic_id"].nil? || config["trigger_topic_id"] == origin.topic_id

        comment_id = config["current_comment_id"] || origin.trigger_event_payload&.dig("comment", "id")
        context[KeepLoop::CONTINUATION_KEY] = { "comment_id" => comment_id, "generation" => config["generation"] }.compact
        origin.update_columns(trigger_event_payload: (origin.trigger_event_payload || {}).merge(KeepLoop::CONTINUED_KEY => true))
        # Bump even while running so an in-flight check of the asking turn goes stale.
        resume = config["state"] == "awaiting_user" && !creative.saved_loop_agent_unavailable?(topic: origin.topic_id)
        LoopState.update!(creative, topic: origin.topic_id) do |current|
          current["state"] = "running" if resume
          LoopState.bump_control_version(current)
        end
      end
    end
  end
end
