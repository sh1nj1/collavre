module Collavre
  module Orchestration
    module TaskCancellation
      module_function

      def cancel(task)
        # These statuses count against the topic slot (occupying_topic_slot) yet no
        # live worker will run AiAgentJob's ensure-block drain for them:
        #   - delegated / pending_approval already returned from the job holding the
        #     slot (should_release = false) — awaiting an MCP reply / approval.
        #   - pending may be a waiter that dequeue_next_for_topic promoted
        #     queued -> pending before its job starts; once cancelled, that job
        #     early-returns at the top of #perform and never reaches the ensure drain.
        # So free the agent slot and drain the topic queue here — otherwise
        # cancelling the blocker leaves agent capacity and the next waiter stuck
        # until stuck recovery. release!/dequeue are idempotent (dequeue is bounded
        # by topic_at_capacity?), so a racing live worker that also drains is harmless.
        previous_status = task.cancel_if_active!
        return false unless previous_status

        held_slot_without_worker = held_slot_without_worker?(task, previous_status)

        # The third door a waiter leaves the queue through without ever being
        # promoted — "queued" is in the whitelist above, so the user's own stop
        # button is one of them. Its "task" notice names this task, and a notice
        # naming a task that is no longer queued cancels nothing when dismissed:
        # a stop button for work that can no longer be stopped. Nothing else
        # collects it either — the task is never promoted, so
        # cleanup_waiter_notice! never runs for it, and the drained sweep needs
        # the topic queue to empty, which any sibling waiter prevents.
        remove_waiting_notices(task)

        release_slot_and_drain(task) if held_slot_without_worker && task.agent

        true
      end

      def cancel_delegated_tasks(tasks, agent)
        return if tasks.empty?

        tracker = Orchestration::ResourceTracker.for(agent)
        tasks.find_each do |task|
          next unless task.cancel_if_active!(statuses: %w[delegated], pending_tool_call: nil)

          tracker.release!(task.id)

          Orchestration::AgentOrchestrator.dequeue_next_for_topic(task.topic_id, task.creative_id)
        end
      end

      def cancel_pending_tasks(tasks, agent)
        return if tasks.empty?

        tracker = Orchestration::ResourceTracker.for(agent)
        drained_topics = {}
        tasks.find_each do |task|
          previous_status = task.cancel_if_active!(statuses: %w[queued pending running suspended])
          next unless previous_status

          was_running = previous_status == "running"
          tracker.release!(task.id) if was_running
          remove_waiting_notices(task)
          drained_topics[task.topic_id] ||= task.creative_id
        end

        # Drain each affected topic's queue once, AFTER all of this session's
        # pre-dispatch tasks are cancelled. The delegated path dequeues per
        # task, but it never cancels queued tasks; this path does. A per-task
        # dequeue here could promote one of our own still-queued tasks to
        # pending mid-loop, only for the loop to cancel it — and its AiAgentJob
        # early-returns on "cancelled" without dequeuing, re-stranding a live
        # sibling's queued task on the same shared topic. Draining once at the
        # end (when none of our tasks remain queued) promotes the sibling's
        # task instead of ours.
        drained_topics.each do |topic_id, creative_id|
          Orchestration::AgentOrchestrator.dequeue_next_for_topic(topic_id, creative_id)
        end
      end

      def remove_waiting_notices(task)
        Comment.remove_waiter_notices!(
          creative_id: task.creative_id, topic_id: task.topic_id, task_ids: task.id
        )

        # With coalescing on this waiter had no notice of its own — the topic's
        # shared one spoke for it, and the call above deliberately does not touch
        # that kind. Same stranding, one row over.
        return unless task.creative_id

        Comment.remove_stranded_waiting_notices!(
          creative_id: task.creative_id, topic_id: task.topic_id
        )
      end

      # A running task normally drains through its live worker. One whose worker
      # is gone (shut down mid-turn by a deploy) never will, and the waiters
      # behind it would sit queued until stuck detection — drain here instead.
      def held_slot_without_worker?(task, previous_status)
        return true if Task::HELD_SLOT_WITHOUT_WORKER.include?(previous_status)

        previous_status == "running" && !Collavre::Orchestration::ExecutionOwner.alive?(task)
      end

      def release_slot_and_drain(task)
        Collavre::Orchestration::ResourceTracker.for(task.agent).release!(task.id)
        Collavre::Orchestration::AgentOrchestrator.dequeue_next_for_topic(task.topic_id, task.creative_id)
      end
      private_class_method :held_slot_without_worker?, :release_slot_and_drain
    end
  end
end
