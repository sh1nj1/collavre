module Collavre
  module Orchestration
    class CommentWithdrawal
      def initialize(comment)
        @comment = comment
      end

      def call(tasks)
        stranded_scopes = []

        # Cancel tasks anchored to or rendering this merged comment (no creative_id scoping —
        # CommentMoveService can change comment.creative_id without updating
        # existing tasks, so scoping would miss moved-comment tasks).
        # Include approval-paused and delegated work: both can resume side effects
        # after withdrawal and keep holding the topic/agent slot without a worker.
        tasks.each do |task|
          # An un-started task can be the survivor of a coalesced burst, answering
          # several comments at once. Cancelling it because its anchor was deleted
          # would throw away the absorbed comments too — they have no task of their
          # own left (TaskCoalescer cancelled those) and no other delivery path
          # (session-backed agents receive only the trigger). Re-anchor onto the
          # newest surviving merged comment instead; only a task with nothing left
          # to say is cancelled.
          previous_status = cancel_task_for_withdrawn_source(task)
          next unless previous_status

          # A waiter cancelled here leaves the queue without ever being promoted,
          # exactly as a folded one does — so the notice that spoke for it is left
          # naming a task no longer queued, and its stop button cancels nothing.
          # This door needs no policy change at all: the opt-out posts the notice,
          # deleting the prompt cancels the waiter, and a sibling still parked
          # keeps the drained sweep from ever running.
          Comment.remove_waiter_notices!(
            creative_id: task.creative_id, topic_id: task.topic_id, task_ids: task.id
          )

          # …and with coalescing on there is no per-deferral notice to take down:
          # the waiter's signal is the topic's *shared* one, which the call above
          # deliberately leaves alone. If this cancellation was the last thing that
          # notice spoke for, nothing else will ever collect it. Swept after the
          # loop, once every task this deletion cancels has left the queue.
          stranded_scopes << [ task.creative_id, task.topic_id ]

          # Match explicit Stop: these states have no worker to release their
          # reservation and drain the topic queue after cancellation.
          next unless Task::HELD_SLOT_WITHOUT_WORKER.include?(previous_status)
          if task.agent
            Collavre::Orchestration::ResourceTracker.for(task.agent).release!(task.id)
          end
          Collavre::Orchestration::AgentOrchestrator.dequeue_next_for_topic(task.topic_id, task.creative_id)
        end

        # Cancel queued tasks when a user DELETES their waiting notice. Gated to
        # topic_concurrency_defer notices: only the :deferred path queues a topic
        # waiter, so a :delayed (busy / rate_limited) "⏳" notice — which shares the
        # prefix but has no waiter of its own — must not cancel an unrelated queued
        # waiter that happens to share the topic. Also skipped when the notice is
        # removed by promotion cleanup (suppress_waiter_cancellation): there the
        # waiter is being advanced, not abandoned, and cancelling other still-queued
        # waiters would drop their work (multi-slot orphan recovery must not cancel
        # the rest).
        stranded_scopes.uniq.each do |cancelled_creative_id, cancelled_topic_id|
          next unless cancelled_creative_id

          Comment.remove_stranded_waiting_notices!(
            creative_id: cancelled_creative_id, topic_id: cancelled_topic_id
          )
        end

        if @comment.waiting_notice? && @comment.topic_concurrency_defer? && !@comment.suppress_waiter_cancellation
          cancel_queued_tasks_for_waiting_notice
        end
      end

      def cancel_task_for_withdrawn_source(task)
        return unless dispatch_source_ids(task).include?(@comment.id)
        return if reanchor_coalesced_task(task)

        cancel_source_task(task)
      end

      private

      def reanchor_coalesced_task(task)
        return false if task.workflow?
        return false unless %w[queued pending].include?(task.status)

        Task.transaction { reanchor_locked_task(task) }
      rescue ActiveRecord::RecordNotFound
        # The task went away between the scan and the lock (a cascading delete).
        # Nothing to rescue, and nothing left to cancel either.
        false
      end

      def cancel_source_task(task)
        task.workflow? ? Workflow::FixedAnchor.withdraw!(task) : task.cancel_if_active!
      end

      def dispatch_source_ids(task)
        Comment.dispatch_source_ids(task)
      end

      def replay_route_preserved?(task, payload)
        CliProxy::ReplayClaims.ids(payload).empty? || CliProxy::ReplayRouting.permitted?(payload, task.agent)
      end

      # Move a coalesced task off this (deleted) comment and onto the newest of
      # the comments it had absorbed. Returns true when the task was rescued, so
      # the caller skips cancellation.
      #
      # Only un-started tasks: a `running`/`delegated` task has already been handed
      # its payload, so re-anchoring changes nothing and deleting the prompt must
      # still stop the turn.

      # The lock body. `task` is the object cancel_pending_tasks' scan loaded, and
      # everything derived here has to come from the row as it stands *now*:
      # TaskCoalescer folds a sibling into this same task under a lock this path
      # never took, so a fold committing between that scan and the write below
      # would be overwritten by the pre-fold payload — and the absorbed sibling is
      # already cancelled, so its comment has no task left to answer it.
      #
      # lock! reloads in place rather than into a second object: the caller keeps
      # using this instance (it cancels the task when we return false), so swapping
      # identity here would hand it stale attributes.
      #
      # Status is re-read for the same reason. A snapshot that said `queued` may
      # have been promoted and started since, and a started turn has already been
      # handed its payload — deleting the prompt must stop it, not re-target it.
      def reanchor_locked_task(task)
        task.lock!
        return false if task.workflow?
        return false unless %w[queued pending].include?(task.status)

        payload = task.trigger_event_payload || {}
        merged = dispatch_source_ids(task) - [ @comment.id ]
        return false if merged.empty?

        # Anything else in the merge window may have been deleted too. Newest by id:
        # created_at is stamped per writing process, so a burst can carry skewed or
        # tied timestamps (same reason MergedTriggerComments orders by id).
        #
        # Scoped to this turn's creative/topic: a merged comment moved elsewhere
        # while the task waited (CommentMoveService#perform_move reassigns
        # creative_id) is no longer part of it, and adopting it as the anchor would
        # point the reply at a creative the agent may have no share on.
        #
        # The turn is the TASK's scope, not this comment's. cancel_pending_tasks
        # looks tasks up with no creative scoping precisely because a move rewrites
        # the comment without touching the task it triggered — so an anchor moved
        # away and then deleted would be searching the creative it was moved *to*,
        # find nothing there, and cancel a turn whose absorbed comments are all
        # still sitting in the creative the task belongs to.
        #
        # Asked through MergedTriggerComments.in_turn, the same predicate that
        # decides what the turn delivers. Eligibility is not only about *where* a
        # comment is: a comment made private (or turned into an approval surface)
        # after it was absorbed is one dispatch_to_orchestration would refuse to
        # trigger on, and in_turn already drops it from the merged blocks. The
        # anchor is delivered as the trigger itself, with no filter in front of
        # it, so a lookup of its own here is how withdrawn content reaches the
        # agent through the one door that never filters.
        in_scope = Collavre::AiAgent::MergedTriggerComments
                     .in_turn(merged, "creative" => { "id" => task.creative_id },
                                      "topic" => { "id" => task.topic_id })
                     .order(:id).to_a
        # Withdrawing a merged source need not move a still-valid anchor.
        replacement = in_scope.find { |comment| comment.id == payload.dig("comment", "id").to_i } || in_scope.last
        return false unless replacement

        # Through the same door the refresh uses, so the promotion is recorded as
        # an acquired anchor either way: this task was created to answer the
        # comment being deleted, not this one.
        payload = Collavre::Orchestration::TaskCoalescer.reanchor_payload(payload, replacement)
        payload = payload.merge(
          # Rebuilt from the in-scope ids rather than merged through
          # absorb_into_payload, which would fold the out-of-scope ones straight
          # back in from the payload it starts from. The new anchor is excluded so
          # the promoted comment is not delivered twice.
          Collavre::Orchestration::TaskCoalescer::PAYLOAD_KEY =>
            (in_scope.map(&:id) - [ replacement.id ]).sort
        )
        return false unless replay_route_preserved?(task, payload)

        task.update!(trigger_event_payload: payload)

        Rails.logger.info(
          "[Comment#cancel_pending_tasks] Re-anchored coalesced task #{task.id} from deleted " \
          "comment #{@comment.id} to comment #{replacement.id}"
        )
        true
      end

      # Cancel *every* queued waiter this notice speaks for, not just the newest.
      #
      # Cancelling one was right while each deferral posted its own notice: the
      # newest queued task was the one that notice belonged to. A topic now gets
      # exactly one deduplicated notice
      # (Orchestration::WaitingNoticeManager.with_deduped_topic_notice), and with
      # topic_max_concurrent_jobs > 1 it can stand for waiters from several agents
      # — coalescing folds same-agent siblings only. Deleting it while cancelling
      # one of them leaves the rest queued with nothing on screen representing
      # them and no stop control, and nothing reposts a notice until the next
      # deferral happens by.
      #
      # …but only a notice that actually *was* deduplicated. With
      # coalesce_pending_tasks off, post_waiting_notice deliberately skips the
      # dedup path and posts one notice per deferral: there the 1:1 still holds and
      # cancelling every queued task would let a user discard unrelated waiters by
      # dismissing one notice, defeating the opt-out.
      #
      # Which kind this is comes off the row (waiting_notice_scope), written by
      # whichever door posted it. It used to be inferred from whether a sibling
      # notice still stood, on the reasoning that the dedup path allows a topic
      # exactly one — but the two kinds coexist as soon as the policy differs
      # between agents or changes while a topic still has waiters, and then the
      # inference inverts: the shared notice reads as a per-deferral one and takes
      # down the newest queued waiter, which is very likely the one the *other*
      # notice speaks for. A row cannot be classified by its neighbours when the
      # neighbours are a different kind.
      #
      # Queued only. A task holding the topic slot (pending/running/…) is not
      # waiting on anything; the notice surfaces it separately as
      # topic_blocking_task, with its own stop button.
      def cancel_queued_tasks_for_waiting_notice
        @comment.represented_queued_waiters.each { |task| task.update!(status: "cancelled") }

        # Cancelling is the other way a topic queue empties, and it has no
        # promotion behind it to run the drained check. The notices that spoke for
        # the waiters just cancelled went with them — this one is being destroyed,
        # and a per-deferral sibling names a task that is now cancelled — but a
        # *shared* notice is only ever taken down by that check, so without this
        # it is left on screen describing a wait that is over.
        Comment.remove_stranded_waiting_notices!(creative_id: @comment.creative_id, topic_id: @comment.topic_id)
      end
    end
  end
end
