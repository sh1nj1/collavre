module Collavre
  class AgentAttempt
    def call(task, agent)
      # This attempt's generation. If the turn is suspended and resumed while
      # this worker is still unwinding, the resumed attempt owns the row.
      attempt_generation = Orchestration::ExecutionFence.generation(task)

      # Reserve resources before starting work
      tracker = Orchestration::ResourceTracker.for(agent)
      # Reserve under the stable task.id, not the per-run job_id: a task can
      # outlive the job that reserved its slot (Claude Channel tasks wait on an
      # MCP reply, pending_approval tasks pause on ApprovalPendingError), and
      # every external release path — TasksController#cancel, stuck recovery,
      # agent teardown — releases! by task.id. A job_id key would leave those
      # releases unmatched, leaking the slot until the cache expiry.
      is_claude_channel_agent = agent.claude_channel_agent?
      resource_id = task.id
      tracker.reserve!(resource_id)
      should_release = true

      begin
        should_release = run_attempt(task, attempt_generation, is_claude_channel_agent)
      rescue ApprovalPendingError
        # Task status already set to pending_approval by AiAgentService
        # Don't release resources yet - task will resume
        should_release = false
        Rails.logger.info("AiAgentJob paused for task #{task.id}: awaiting tool approval")
      rescue TurnDeadlineError
        # AgentLifecycleManager already wrote the terminal status inside this
        # call stack. Restore/settle of dropped dispatches needs nothing extra:
        # fail_while_worker_settles! marked the row, and the ensure below
        # settles it.
        Rails.logger.info("AiAgentJob turn deadline exceeded for task #{task.id}")
      rescue CancelledError
        # Task status already set to "cancelled" by Comment callback
        Rails.logger.info("AiAgentJob cancelled for task #{task.id}: trigger message deleted")
        # Where a turn stopped mid-answer settles. The cancel was committed in
        # another process while this worker was inside the provider call, so
        # Task's status callback declined to decide
        # (Task#ended_while_worker_settles?) and this is the first moment either
        # answer exists: AiAgentService's ensure has recorded whether the
        # payload got there on the way up to here.
        # Reloaded because the status was written to the row by somebody else.
        restore_cancelled_delivery!(task, attempt_generation)
      rescue StandardError => e
        fail_turn!(task, attempt_generation, e)
      ensure
        # Guarantee resource release for all paths except pending_approval
        settle_attempt!(task, attempt_generation, (tracker if should_release))
      end
    end

    private

    def run_attempt(task, generation, channel)
      if Workflow::RoutedTool.handles?(task)
        AiAgentService.new(task).authorize_routed_tool!
        return true unless Workflow::FixedAnchor.validate!(task)
        Workflow::RoutedTool.call(task, generation)
      else
        service = AiAgentService.new(task)
        return true if channel && !hand_to_channel!(service, task, generation)
        return true unless Workflow::FixedAnchor.validate!(task)
        service.call
        return false if channel # Hold capacity until the channel replies or cancels.
      end
      transition_running_task!(task, generation, status: "done")
      true
    end

    def restore_cancelled_delivery!(task, attempt_generation)
      task.with_lock do
        next if Orchestration::ExecutionFence.superseded?(task, attempt_generation)

        Orchestration::DeliveryRecord.restore_if_undelivered!(task)
      end
    end

    # Screened while still running, so an unanswered screening can pause the
    # turn for approval before anything is handed to the session.
    #
    # For Claude Channel agents, transition to "delegated" BEFORE dispatching.
    # The MCP client can receive the broadcast and POST /reply on a different
    # thread before AiAgentService#call returns; the reply handler only looks
    # for status: "delegated" tasks, so a late update! would leave the
    # already-answered task stuck in delegated until stuck recovery.
    #
    # Atomic running -> delegated transition. If AgentsController#destroy
    # races us between reserve! and this line and flips the task to
    # "cancelled", the locked status check fails, we skip dispatch, and the
    # caller's ensure block releases the slot. A separate reload + update!
    # would let the cancel slip in between.
    def hand_to_channel!(service, task, attempt_generation)
      service.screen_channel_turn!
      return true if delegate_to_channel!(task, attempt_generation)

      Rails.logger.info(
        "[AiAgentJob] Claude Channel task #{task.id} not in running state " \
        "(status=#{task.status}); skipping dispatch"
      )
      false
    end

    # Give back what the attempt held once its worker is out — unless the turn
    # was suspended and resumed under it: the resumed attempt now owns the
    # task-keyed reservation, the row's settling and the drain when it ends.
    def settle_attempt!(task, attempt_generation, tracker)
      settled_task = Task.find_by(id: task.id)
      return tracker&.release!(task.id, tokens_used: 0) unless settled_task
      return unless release_attempt_slot!(settled_task, attempt_generation, tracker)


      if Orchestration::DeliveryRecord.worker_settling?(settled_task.trigger_event_payload)
        # StuckDetector failed this row while this worker was still in the
        # provider call. The worker is out now, so remove the deferral and ask
        # the restore question from the handoff evidence AiAgentService wrote.
        Orchestration::DeliveryRecord.settle_worker!(settled_task)
        Orchestration::DeliveryRecord.restore_if_undelivered!(settled_task.reload)
      end
      return unless settled_task.trigger_event_payload&.key?("topic") &&
                    %w[done failed cancelled escalated].include?(settled_task.status)

      Orchestration::AgentOrchestrator.dequeue_next_for_topic(settled_task.topic_id, settled_task.creative_id)
    end

    # The slot is keyed by task.id, so a resumed attempt reserves the very key
    # this one holds. Check the fence and release under the task lock that
    # recovery (RedeliveredExecution, TaskResumer) uses to set an attempt
    # aside: either this release lands before the turn is retired — and so
    # before the resumed attempt reserves — or this attempt sees itself
    # superseded and leaves the slot alone. Checking on an unlocked read and
    # releasing afterwards could erase the resumed attempt's reservation.
    # @return [Boolean] whether this attempt still owned the turn.
    def release_attempt_slot!(task, attempt_generation, tracker)
      task.with_lock do
        next false if Orchestration::ExecutionFence.superseded?(task, attempt_generation)

        tracker&.release!(task.id, tokens_used: 0)
        true
      end
    end

    def fail_turn!(task, attempt_generation, error)
      # Orchestration::TaskResumer already suspended the task and handed back
      # its slot; it will be resumed as the same row. Writing `failed` here
      # would end a turn that is only paused.
      if error.is_a?(TaskSuspendedError)
        return Rails.logger.info("AiAgentJob suspended for task #{task.id} (reason=#{task.reload.suspend_reason})")
      end

      # Locked and fenced like every other write this worker makes: the error
      # may surface after recovery (a redelivered job, a crash sweep) has set
      # this attempt aside and suspended or resumed the turn. The row belongs
      # to that recovery now, and a failed execution recorded for this job
      # would be picked up as a crash a second time — so step aside quietly.
      unless mark_turn_failed!(task, attempt_generation)
        return Rails.logger.info(
          "AiAgentJob error on superseded attempt of task #{task.id} ignored: #{error.class}: #{error.message}"
        )
      end

      Rails.logger.error("AiAgentJob failed for task #{task.id}: #{error.message}")
      raise error
    end

    def mark_turn_failed!(task, attempt_generation)
      task.with_lock do
        next false if Orchestration::ExecutionFence.superseded?(task, attempt_generation) || task.suspended?

        task.update!(status: "failed")
        true
      end
    end

    # A terminal status can be written by Stop/StuckDetector after the service's
    # last lifecycle checkpoint but before this job records its outcome. Lock
    # and re-check the row so normal completion/retry cannot overwrite that
    # external winner.
    def transition_running_task!(task, attempt_generation, **attributes)
      task.with_lock do
        raise TaskSuspendedError if Orchestration::ExecutionFence.superseded?(task, attempt_generation)
        raise CancelledError unless task.status == "running"

        task.update!(attributes)
      end
    end

    # The handoff marker is written with the status so recovery never sees a
    # delegated row without it. Columns only, as the update_all this replaced:
    # the Channel reply path owns what happens once the row is delegated.
    def delegate_to_channel!(task, attempt_generation)
      task.with_lock do
        next false unless task.status == "running"
        next false if Orchestration::ExecutionFence.superseded?(task, attempt_generation)

        task.update_columns(
          status: "delegated",
          trigger_event_payload: Orchestration::ExecutionFence.pending_handoff(task.trigger_event_payload),
          updated_at: Time.current
        )
        true
      end
    end
  end
end
