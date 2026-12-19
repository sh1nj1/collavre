# frozen_string_literal: true

module Collavre
  module Quota
    # Keep the provider quota boundary outside the ordinary completion path:
    # quota never becomes a successful empty answer or an AI Error reply.
    module AgentExecution
      private

      def with_quota_recovery
        Recovery.guard!(@task)
        @quota_execution_generation = Orchestration::ExecutionFence.generation(@task)
        yield
      rescue ExceededError => error
        @streamer&.finalize
        result = Recovery.suspend!(@task, error, expected_generation: @quota_execution_generation)
        unless result
          release_lost_suspension(@quota_execution_generation)
          raise CancelledError
        end
        @lifecycle_manager&.broadcast_status("idle")
        raise TaskSuspendedError
      end

      def track_quota_success
        yield.tap do
          if @client.respond_to?(:last_handoff_failed?) && !@client.last_handoff_failed?
            Recovery.succeeded!(@agent, task: @task, execution_generation: @quota_execution_generation)
          end
        end
      end
    end
  end
end
