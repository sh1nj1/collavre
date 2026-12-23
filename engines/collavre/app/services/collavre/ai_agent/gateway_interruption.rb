# frozen_string_literal: true

module Collavre
  module AiAgent
    # Suspends a turn that something outside the agent cut short instead of
    # ending it with an "AI Error" reply: the agent gateway went away
    # mid-request, or the model provider answered that it is at capacity.
    # The turn keeps its Task row and resumes through
    # Orchestration::TaskResumer; ResumeContext tells the resumed attempt what
    # the user has already seen and which actions already ran.
    module GatewayInterruption
      # Leave the gateway a moment to come back before the first resume
      # attempt. A health probe that sees it online resumes the turn sooner
      # (Orchestration::AgentRecoveryTrigger); the recurring sweep is the
      # backstop.
      RESUME_DELAY = 30.seconds
      # Provider overload usually clears within minutes. Jitter keeps turns
      # suspended together from retrying in lockstep; TaskResumer::MAX_RESUMES
      # bounds the attempts before the turn is escalated.
      CAPACITY_RESUME_DELAY = 60.seconds
      CAPACITY_RESUME_JITTER = 30

      private

      def with_gateway_recovery
        @gateway_execution_generation = Orchestration::ExecutionFence.generation(@task)
        yield
      rescue GatewayInterruptedError
        suspend_interrupted_turn("gateway_restart", RESUME_DELAY.from_now)
      rescue ProviderCapacityError
        suspend_interrupted_turn("provider_capacity", CAPACITY_RESUME_DELAY.from_now + rand(CAPACITY_RESUME_JITTER).seconds)
      end

      def suspend_interrupted_turn(reason, resume_not_before)
        @streamer&.finalize
        suspended = Orchestration::TaskResumer.suspend!(
          @task, reason: reason, resume_not_before: resume_not_before,
                 execution_generation: @gateway_execution_generation
        )
        # Lost the race to a Stop, a reply or a newer execution.
        unless suspended
          release_lost_suspension(@gateway_execution_generation)
          raise CancelledError
        end

        @lifecycle_manager&.broadcast_status("idle")
        raise TaskSuspendedError
      end
    end
  end
end
