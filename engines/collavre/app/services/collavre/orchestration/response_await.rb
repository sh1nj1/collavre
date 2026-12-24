# frozen_string_literal: true

module Collavre
  module Orchestration
    # One turn waiting for the answer to one instruction it posted.
    #
    # The record is a task_action of the waiting turn:
    #   payload  comment_id (the instruction), then resume_task_id
    #   result   the answer as it was when the child finished (ResponseContext)
    #   status   pending -> done, once the continuation exists
    #
    # The waiting turn itself ends normally, giving back its slot; the answer
    # starts a new turn in its topic (ResponseCallbackJob). Nothing stays
    # suspended if the child never answers.
    module ResponseAwait
      ACTION_TYPE = "response_awaited"
      # In a continuation's payload: the await that started it.
      ORIGIN_KEY = "response_await_id"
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

      # The open awaits a finished turn may settle: its own, whose answer may
      # have arrived first, and those of the instructions it answered.
      def settled_by(task)
        awaits = open.to_a
        return [] if awaits.empty?

        ids = instruction_ids(task)
        awaits.select { |await| await.task_id == task.id || ids.include?(await.payload["comment_id"]) }
      end

      # Reloaded: a dispatch refused in favour of a running turn is written to
      # its row by another process. If that turn never reached its provider the
      # refused dispatch is restored, and the restored task answers instead.
      def instruction_ids(task)
        payload = Task.find(task.id).trigger_event_payload || {}
        origin = TaskAction.find_by(id: payload[ORIGIN_KEY])&.task if payload[ORIGIN_KEY]
        ids = [ task.trigger_comment_id, *payload[TaskCoalescer::PAYLOAD_KEY] ]
        ids += DeliveryRecord.dropped_ids_in(payload) unless task.ended_undelivered?
        ids.compact.map(&:to_i) + (origin ? instruction_ids(origin) : [])
      end

      # The answer to store, or nil while there is none to wait out.
      def capture(await, answering_task = nil)
        candidates = [ answering_task, *Tools::TaskLineage.for_comment(await.payload["comment_id"]).order(:id) ].compact
        task = candidates.lazy.filter_map { |candidate| concluding_task(candidate) }.first
        task && snapshot(await, task)
      end

      # A turn that delegated further is concluded by its own continuation. A
      # login prompt is replayed as another task for the same instruction.
      def concluding_task(task)
        while (await = for_task(task))
          task = Task.find_by(id: await.payload["resume_task_id"])
          return unless task
        end
        task if task.done? && !task.trigger_event_payload&.key?("engine_login")
      end

      def snapshot(await, task)
        comment = FinalAnswer.comment_for(task)
        comment = nil unless comment && readable?(comment, await.task.agent)
        instruction = Comment.find_by(id: await.payload["comment_id"])
        {
          "status" => task.status, "task_id" => task.id, "topic_id" => task.topic_id, "agent" => task.agent.display_name,
          "comment_id" => comment&.id, "instruction" => instruction&.content.to_s.truncate(ResponseContext::INSTRUCTION_LIMIT)
        }.merge(ResponseContext.content_fields(comment&.content))
      end

      def readable?(comment, agent)
        Tools::TopicAuthorizer.authorize_creative!(comment.creative, :read, user: agent)
        true
      rescue Tools::PermissionDeniedError
        false
      end
    end
  end
end
