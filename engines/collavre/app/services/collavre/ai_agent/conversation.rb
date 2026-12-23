module Collavre
  module AiAgent
    module Conversation
      private

      def execute_llm_conversation
        track_quota_success { run_conversation }
      end

      def run_conversation
        start_llm_turn!
        messages_data = build_judged_messages
        log_action("prompt_generated", messages_data.slice(:messages, :history_omitted, :history_truncated))

        rendering_context = prepare_rendering_context
        system_prompt = render_system_prompt(rendering_context)

        resolved = resolve_session_context(messages_data, system_prompt)

        # Write down what this turn is about to hand the agent, before it hands it
        # over. A comment that landed after this task was dispatched and got swept
        # into the history window has been read by the agent, and the dispatch
        # still on its way for it should be dropped rather than queued behind this
        # turn. Recorded off `resolved` — after the session filter — because a
        # session-backed agent is sent only its :trigger and swallows nothing.
        # Approval snapshots omit newly rebuilt history; those comments still need dispatch.
        Orchestration::DeliveryRecord.record!(@task, resolved) unless restoring_approval_snapshot?

        prepare_response_stream
        generation = Orchestration::ExecutionFence.generation(@task)
        @client = build_ai_client(resolved[:system_prompt])
        Current.set(agent_lifecycle: @lifecycle_manager) { stream_with_handoff(resolved) }

        # ...and write down when the handing over did not happen. The record
        # above licences discarding other dispatches on the strength of the agent
        # having read their comments; a request that never reached the provider
        # read nothing. AiAgentJob finishes this task `done` either way, so
        # without this the delivered ending is the one it ends in. See
        # Orchestration::DeliveryRecord::HANDOFF_FAILED_KEY.
        Orchestration::DeliveryRecord.mark_handoff_failed!(@task) if @client.last_handoff_failed?

        # Signal thinking state during finalize so the indicator shows ⏳
        @lifecycle_manager.broadcast_status("thinking")

        log_action("completion", { response: @streamer.content })

        finalized_comment = finalize_response
        if @client.respond_to?(:failure_kind)
          ProviderFailure.record(@task, finalized_comment, @client.failure_kind, generation)
        end
        # Stop/failure can land while the finalizer persists and broadcasts the
        # reply. Revalidate before dispatching that reply to other agents.
        @lifecycle_manager.check_cancelled!(force: true)
        dispatch_a2a(finalized_comment) unless @finalizer&.review_flow
        # A2A dispatch may itself perform I/O. Keep the normal return path from
        # handing a stale "success" to AiAgentJob after a terminal transition.
        @lifecycle_manager.check_cancelled!(force: true)

        @lifecycle_manager.broadcast_status("idle")

        @streamer.content
      rescue CliProxy::EngineUnauthenticatedError, ProviderLogin::Required => error
        handle_engine_login(error)
      end

      def prepare_response_stream
        @reply_comment = create_reply_comment_if_needed

        @lifecycle_manager = AiAgent::AgentLifecycleManager.new(
          task: @task,
          agent: @agent,
          creative: @creative
        )

        @streamer = AiAgent::ResponseStreamer.new(
          reply_comment: @reply_comment,
          creative: @creative
        )

        @lifecycle_manager.broadcast_status("thinking")
      end
    end
  end
end
