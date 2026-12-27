# frozen_string_literal: true

module Collavre
  # Stores the answer a turn awaits and, once that turn has ended, continues it
  # in its own topic. Locking the await creates at most one continuation; the
  # await stays open until that continuation starts, so a lost enqueue is
  # repeated by ResponseAwaitSweepJob. A repeated job starts nothing twice.
  class ResponseCallbackJob < ApplicationJob
    include TurnContinuation

    queue_as :ai_agents

    EVENT_NAME = "a2a_response"

    def perform(await_id)
      await = TaskAction.find_by(id: await_id, action_type: Orchestration::ResponseAwait::ACTION_TYPE)
      topic = Topic.find_by(id: await&.task&.topic_id)
      return unless topic

      task = topic.with_lock { await.with_lock { settle(await) } }
      start_continuation(task) if task
    end

    private

    def settle(await)
      return unless await.status == "pending"
      return unstarted_continuation(await) if await.payload["resume_task_id"]

      origin = await.task
      await.update!(result: Orchestration::ResponseAwait.capture(await)) unless await.result
      return unless await.result && resumable?(origin)

      create_task(await, origin).tap do |task|
        await.update!(payload: await.payload.merge("resume_task_id" => task.id))
      end
    end

    def unstarted_continuation(await)
      task = Task.find_by(id: await.payload["resume_task_id"], status: %w[queued pending])
      await.update!(status: "done") unless task
      task
    end

    def resumable?(origin)
      origin.done? && origin.creative&.has_permission?(origin.agent, :feedback)
    end

    def create_task(await, origin)
      parent = SystemEvents::Envelope.in(origin.trigger_event_payload)
      create_continuation!(
        create_notice(await.result, origin), origin, EVENT_NAME,
        Orchestration::ResponseContext::KEY => await.result,
        Orchestration::ResponseAwait::ORIGIN_KEY => await.id,
        SystemEvents::Envelope::KEY => SystemEvents::Envelope.child(EVENT_NAME, parent: parent, source: "a2a").to_h,
        "usage_requester_attribution" => origin.usage_attribution.slice("requester_ids", "source_comment_ids", "unknown_requester")
      )
    end

    # Names the answering agent only; the answer stays where it was written.
    def create_notice(result, origin)
      locale = AiAgent::PromptLocale.locale_for(AiAgent::TaskWorkspaceUser.resolve(origin))
      origin.creative.comments.create!(
        topic_id: origin.topic_id, user: origin.agent, skip_default_user: true, skip_dispatch: true, skip_create_notifications: true,
        content: I18n.t("collavre.response_await.notice", locale: locale, agent: result["agent"], task_id: result["task_id"])
      )
    end
  end
end
