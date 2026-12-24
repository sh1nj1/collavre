# frozen_string_literal: true

module Collavre
  class Task
    # Hands a finished turn's answer to the turn that awaits it.
    module ResponseCallback
      extend ActiveSupport::Concern

      included do
        after_update_commit :settle_response_awaits, if: -> { saved_change_to_status? && done? }
      end

      private

      def settle_response_awaits
        Orchestration::ResponseAwait.settled_by(self).each { |await| ResponseCallbackJob.perform_later(await.id, id) }
      rescue StandardError => e
        # The turn is finished; ResponseAwaitSweepJob retries the callback.
        Rails.logger.error("[ResponseCallback] Enqueue failed for task #{id}: #{e.class}: #{e.message}")
      end
    end
  end
end
