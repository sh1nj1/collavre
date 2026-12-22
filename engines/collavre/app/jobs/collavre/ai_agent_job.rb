module Collavre
  class AiAgentJob < ApplicationJob
    queue_as :ai_agents
    include DispatchAdmission

    # Allow resuming a task that was pending approval
    def perform(agent_id_or_task, event_name = nil, context = nil, replay_identity = nil)
      return if earlier_run_owns_job?

      agent_id_or_task = Orchestration::TaskResumer.reclaimed_task(job_id) || agent_id_or_task
      if agent_id_or_task.is_a?(Task)
        # Resume existing task
        task = agent_id_or_task
        if task.reload.status == "cancelled"
          # A cancelled task can still be holding the topic slot. Promotion moves
          # a waiter queued -> pending and enqueues this job, and the whole gap
          # from that claim until this line is one where deleting the comment it
          # answers cancels it (Comment#cancel_pending_tasks covers `pending`).
          # Returning bare hands the slot to nobody, so the waiters behind it sit
          # queued until orphan recovery. Same reason the fold's own cancelled
          # branch below drains — this is the earlier door onto it.
          if task.trigger_event_payload&.key?("topic")
            Orchestration::AgentOrchestrator.dequeue_next_for_topic(task.topic_id, task.creative_id)
          end
          return
        end

        agent = task.agent
        return unless admit_keep_resumption(task) { Workflow::TaskAdmission.validate_start!(task) }

        return if reject_offline_resumption?(task, agent)

        # A claimed task holds the topic slot as `pending` from promotion until
        # this line, and a comment arriving in that window parks a waiter that
        # enqueue-time coalescing cannot fold into a non-`queued` sibling. Both
        # turns are still un-started here, so this is the last place the fold
        # can happen — and it must run before the assignment guard below, which
        # reads the payload this may re-anchor.
        Orchestration::AgentOrchestrator.coalesce_at_start!(task)
        if task.reload.status == "cancelled"
          # The fold's re-anchor found no comment left to answer. A `pending`
          # task holds no ResourceTracker reservation yet (reserve! is below),
          # but it does hold the topic slot — drain or the queue stalls.
          Orchestration::AgentOrchestrator.dequeue_next_for_topic(task.topic_id, task.creative_id)
          return
        end

        # Guard: an exclusive primary-agent assignment can also land after a task
        # has already been cleared for execution, so checking at enqueue time is
        # not sufficient. AgentOrchestrator.dequeue_next_for_topic revalidates and
        # then enqueues asynchronously — a pin created in that window is missed —
        # and approval resumption (Comments::ActionExecutor) re-enqueues a
        # pending_approval task with no check at all, after a pause that can last
        # as long as the human takes to approve. Re-check at the moment of
        # execution so a demoted agent cannot answer in a topic that is now
        # exclusively someone else's.
        unless Orchestration::Matcher.prepare_waiting_task!(task)
          Rails.logger.info(
            "[AiAgentJob] Cancelling resumed task #{task.id}: topic #{task.topic_id} " \
            "no longer permits the recorded agent (agent=#{agent.id})"
          )
          cancel_resumed_task(task, agent)
          return
        end

        return unless admit_keep_resumption(task) { Workflow::TaskAdmission.start!(task, execution_job_id: job_id) }
      else
        agent = User.find(agent_id_or_task)
        task = admit_new_dispatch(agent, event_name, context, replay_identity)
        return task unless task.is_a?(Task)
      end

      AgentAttempt.new.call(task, agent)
    end

    private

    # A retired job id, or a redelivered one whose earlier run already owns a
    # task (RedeliveredExecution recovers that task itself).
    def earlier_run_owns_job?
      Orchestration::ExecutionFence.retired?(job_id) || Orchestration::RedeliveredExecution.recover!(job_id)
    end

    # An offline Claude Channel session is expected back (reconnect grace, a restarted
    # client), so the turn is suspended rather than cancelled: the reconnect
    # resumes it as the same row. A session topic's turn waits for that session
    # specifically — another live session of the agent does not answer it.
    def reject_offline_resumption?(task, agent)
      unless agent.claude_channel_agent?
        return false if Quota::Recovery.window_blocked?(agent) || agent.agent_online? || ProviderLogin.setup_turn?(agent, task.trigger_event_payload)

        Rails.logger.info("[AiAgentJob] Cancelling resumed task #{task.id}: agent #{agent.id} is offline")
        cancel_resumed_task(task, agent)
        return true
      end

      return false if Orchestration::TaskResumer.claude_channel_reachable?(agent, task)
      Rails.logger.info(
        "[AiAgentJob] Suspending resumed Claude Channel task #{task.id}: " \
        "session offline (no live presence)"
      )
      if task.workflow?
        Workflow::TaskAdmission.reject_resumption!(task)
      elsif !Orchestration::TaskResumer.suspend!(task, reason: "agent_offline")
        # Not suspendable — an approval-paused turn waits on a person, so it
        # ends as before rather than resume past its approval.
        task.cancel_if_active!
        if task.trigger_event_payload&.key?("topic")
          Orchestration::AgentOrchestrator.dequeue_next_for_topic(task.topic_id, task.creative_id)
        end
      end
      true
    end

    def cancel_resumed_task(task, agent)
      return Workflow::TaskAdmission.reject_resumption!(task) if task.workflow?
      return unless task.cancel_if_active!(statuses: Workflow::TaskAdmission::RESUMPTION_STATUSES)

      # Approval-paused work holds its reservation without a worker ensure block.
      Orchestration::ResourceTracker.for(agent).release!(task.id)
      Orchestration::AgentOrchestrator.dequeue_next_for_topic(task.topic_id, task.creative_id)
    end

    # Create this dispatch's Task row, either admitted (`running`) or parked as
    # a `queued` waiter when the topic's concurrency slot is already taken.
    #
    # Returns the admitted task, or nil when the dispatch was deferred.
    def dispatch_attributes(agent, event_name, context)
      {
        name: "Response to #{event_name}",
        trigger_event_name: event_name,
        trigger_event_payload: context,
        agent: agent,
        topic_id: context&.dig("topic", "id"),
        creative_id: context&.dig("creative", "id")
      }
      .merge(Workflow::TaskAdmission.attributes(context, agent))
    end

    # An admitted row starts executing under this job, so it carries the
    # ExecutionFence stamp from creation; a parked waiter is stamped when it is
    # promoted and started (Workflow::TaskAdmission.start!).
    def running_attributes(attrs)
      attrs.merge(
        status: "running",
        trigger_event_payload: Orchestration::ExecutionFence.stamp(attrs[:trigger_event_payload], job_id: job_id)
      )
    end

    def admit_or_defer!(agent, event_name, context)
      attrs = dispatch_attributes(agent, event_name, context)
      unless topic_admission_scoped?(context)
        return Task.create!(running_attributes(attrs)).tap { record_loop_breaker_turn(agent, context) }
      end

      task, admitted, current_context = nil, false, false
      # A queued row here is a waiter, and what speaks for it is settled now, with
      # the row, before the notice is posted below. Keep admission may wrap
      # both operations in its creative transaction. Persisting the opt-out on
      # the row keeps shared notice deletion from cancelling a deferred turn
      # even when no notice is visible yet.
      # Counting occupants and claiming the slot must be ONE step. Two workers
      # starting within the same millisecond — the exact burst this job defends
      # against — otherwise both read an occupancy below the limit before either
      # inserts its `running` row, and the re-check reproduces the very TOCTOU
      # race it exists to close. Serialize admission on the topic row: every
      # admission for a topic takes the same lock, so the loser reads the
      # winner's committed row.
      Task.transaction do
        next unless Orchestration::TopicSlot.lock_matches_context?(attrs[:topic_id], attrs[:creative_id])

        next unless Workflow::TaskAdmission.permitted?(context, agent)
        current_context = true
        admitted = Orchestration::TopicSlot.available_for?(agent.id, attrs[:topic_id], attrs[:creative_id], context)
        task = Task.create!((admitted ? running_attributes(attrs) : attrs).merge(
          status: admitted ? "running" : "queued",
          # Left nil on an admitted row: it is not waiting, so no notice speaks
          # for it and there is nothing for a stop control to represent.
          waiting_notice_scope: admitted ? nil : waiter_notice_scope(agent, context)
        ))
      end
      return unless current_context

      park_deferred_waiter(task, agent, event_name, context, attrs[:topic_id], attrs[:creative_id]) unless admitted
      # Count where the row is created, before an admitted turn starts and after
      # a deferred turn is parked. A stale context creates no row and no count.
      record_loop_breaker_turn(agent, context)
      task if admitted
    end

    # Record a created turn for the loop breaker's creative-retry count.
    # User-initiated messages are not loop material — a person typing twice is
    # not a runaway — and LoopBreaker skips those itself.
    def record_loop_breaker_turn(agent, context)
      creative_id = context&.dig("creative", "id")
      return unless creative_id

      Orchestration::LoopBreaker.new(context).record_task(
        creative_id, agent.id,
        topic_id: context&.dig("topic", "id"),
        triggered_by_user: context&.dig("comment", "from_ai") != true
      )
    end

    # Which notice will speak for a waiter parked by this dispatch: the topic's
    # shared one when this agent coalesces, its own per-deferral one when it has
    # opted out. Resolved once, at the moment the waiter is created, so the fold,
    # the notice and the shared notice's stop button all read one answer.
    def waiter_notice_scope(agent, context)
      if Orchestration::PolicyResolver.new(context).coalesce_pending_tasks_for?(agent)
        Comment::WAITING_NOTICE_TOPIC
      else
        Comment::WAITING_NOTICE_TASK
      end
    end

    # Is this dispatch subject to the topic concurrency limit at all?
    # Topic-less dispatches are not.
    def topic_admission_scoped?(context)
      context.is_a?(Hash) && context.key?("topic")
    end

    # Finish parking a waiter created by #admit_or_defer!: fold it together with
    # any waiters already parked for the same agent/topic/creative, and surface
    # one "⏳" notice for the topic.
    def park_deferred_waiter(waiter, agent, event_name, context, topic_id, creative_id)
      # Read off the waiter rather than resolved again: folding and the notice are
      # the same policy answer, and asking twice is how they come to disagree
      # about a wait whose policy changed in between.
      if waiter.waiting_notice_scope == Comment::WAITING_NOTICE_TOPIC
        Orchestration::TaskCoalescer.coalesce!(waiter)
      end
      Orchestration::WaitingNoticeManager.post_topic_concurrency_notice(
        creative_id, topic_id, context, agent: agent, waiter: waiter
      )

      Rails.logger.info(
        "[AiAgentJob] Deferred agent #{agent.id} into topic #{topic_id} queue as task " \
        "#{waiter.id}: slot already occupied (event=#{event_name})"
      )

      # A holder may have finished between the admission check and this point,
      # leaving a waiter with nobody left to drain it (its
      # dequeue_next_for_topic already ran). Drain unconditionally: this
      # deferral is not proof the topic is full — with topic_max > 1 an agent
      # defers because *it* is busy while a slot sits free for someone else, and
      # gating on "no occupants at all" would strand that waiter until the
      # unrelated holder finishes. dequeue_next_for_topic re-checks capacity and
      # eligibility under the admission lock, so an over-eager call is a no-op.
      ActiveRecord.after_all_transactions_commit do
        Orchestration::AgentOrchestrator.dequeue_next_for_topic(topic_id, creative_id)
      end

      nil
    end
  end
end
