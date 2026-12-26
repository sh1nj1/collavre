# frozen_string_literal: true

module Collavre
  module Orchestration
    # One turn waiting for the answer to one instruction it posted.
    #
    # The record is a task_action of the waiting turn:
    #   payload  comment_id (the instruction), absorbed_by_task_ids (turns
    #            that read it, so its own dispatch or waiter was dropped), then
    #            resume_task_id
    #   result   the answer as it was when the child finished (ResponseContext)
    #   status   pending -> done, once the continuation has started
    #
    # The waiting turn itself ends normally, giving back its slot; the answer
    # starts a new turn in its topic (ResponseCallbackJob). Nothing stays
    # suspended if the child never answers.
    module ResponseAwait
      ACTION_TYPE = "response_awaited"
      # In a continuation's payload: the await that started it.
      ORIGIN_KEY = "response_await_id"
      ABSORBED_KEY = "absorbed_by_task_ids"
      # An await nobody answered is no longer looked at after this.
      WINDOW = 30.days

      module_function

      def for_task(task)
        TaskAction.find_by(task_id: task.id, action_type: ACTION_TYPE)
      end

      # Literal SQL, so the planner can always match the partial index.
      def open
        TaskAction.where("action_type = 'response_awaited' AND status = 'pending'").where(created_at: WINDOW.ago..)
      end

      # Works on both the SQLite and PostgreSQL json types.
      INSTRUCTION_SQL = "CAST(payload ->> 'comment_id' AS TEXT) IN (:comment_ids)"

      # The open awaits a finished turn may settle: its own, whose answer may
      # have arrived first, and those of the instructions it answered. Every
      # finished turn asks, so unrelated awaits are left in the database.
      def settled_by(task)
        comment_ids = carried_on_turns(task).flat_map { |turn| instruction_ids(turn) }.map(&:to_s)
        open.where("task_id = :task_id OR #{INSTRUCTION_SQL}", task_id: task.id, comment_ids: comment_ids).to_a
      end

      # The turn itself and the turns it carries on.
      def carried_on_turns(task)
        await_id = task.trigger_event_payload&.dig(ORIGIN_KEY)
        origin = TaskAction.find_by(id: await_id)&.task if await_id
        [ task, *(carried_on_turns(origin) if origin) ]
      end

      # Reloaded: a dropped dispatch is written to the row by another process.
      def instruction_ids(task)
        payload = Task.find(task.id).trigger_event_payload || {}
        [ task.trigger_comment_id, *payload[TaskCoalescer::PAYLOAD_KEY], *DeliveryRecord.dropped_ids_in(payload) ].compact
      end

      # Called with the drop itself (DeliveryRecord.claim_drop!): the dropped
      # dispatch leaves no task that links the instruction to the turn.
      def record_absorption!(comment_id, task)
        open.where(INSTRUCTION_SQL, comment_ids: [ comment_id.to_s ]).each do |await|
          await.with_lock do
            await.update!(payload: await.payload.merge(ABSORBED_KEY => Array(await.payload[ABSORBED_KEY]) | [ task.id ]))
          end
        end
      end

      # Called when a waiter is promoted (AgentOrchestrator): the instructions it
      # carries that an earlier turn was already given are answered by that turn,
      # not by whatever the waiter does next. That turn has usually ended, so
      # ResponseAwaitSweepJob picks up its answer.
      def record_deliveries!(context, delivered)
        waiting = [ context.dig("comment", "id"), *context[TaskCoalescer::PAYLOAD_KEY] ].compact.map(&:to_i)
        delivered.each do |turn, comment_ids|
          (waiting & comment_ids).each { |comment_id| record_absorption!(comment_id, turn) }
        end
      end

      # If such a turn never reached its provider, the dropped dispatch is
      # restored and the restored task answers instead.
      def absorbed_by(await)
        Task.where(id: await.payload[ABSORBED_KEY]).order(:id).reject(&:ended_undelivered?)
      end

      # The answer to store, or nil while there is none to wait out. A turn that
      # read the instruction comes first: the task created for it may have been
      # moved on to another comment.
      def capture(await)
        candidates = absorbed_by(await) + Tools::TaskLineage.for_comment(await.payload["comment_id"]).order(:id)
        task = candidates.lazy.filter_map { |candidate| concluding_task(candidate) }.first
        task && snapshot(await, task)
      end

      # A turn that delegated further is concluded by its own continuation, or
      # by the replay of that continuation when it ended in a login prompt.
      def concluding_task(task)
        if (await = for_task(task))
          resumed = Task.find_by(id: await.payload["resume_task_id"])
          return unless resumed

          attempts = Task.where(trigger_comment_id: resumed.trigger_comment_id).order(:id)
          return attempts.lazy.filter_map { |attempt| concluding_task(attempt) }.first
        end
        task if task.done? && !task.trigger_event_payload&.key?("engine_login")
      end

      def snapshot(await, task)
        comment = FinalAnswer.comment_for(task)
        comment = nil unless comment && readable?(comment, await.task.agent)
        instruction = Comment.find_by(id: await.payload["comment_id"])
        instruction = nil unless instruction && readable?(instruction, await.task.agent)
        {
          "status" => task.status, "task_id" => task.id, "topic_id" => task.topic_id,
          "agent_id" => task.agent_id, "agent" => task.agent.display_name,
          "comment_id" => comment&.id, "instruction" => instruction&.content.to_s.truncate(ResponseContext::INSTRUCTION_LIMIT)
        }.merge(ResponseContext.content_fields(comment&.content))
      end

      def readable?(comment, agent)
        Tools::TopicAuthorizer.authorize_creative!(comment.creative, :feedback, user: agent)
        true
      rescue Tools::PermissionDeniedError
        false
      end
    end
  end
end
