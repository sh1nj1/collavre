module CollavreOpenclaw
  # Deletes callback nonces that expired without being used.
  class PendingCallbackPruneJob < ApplicationJob
    def perform
      PendingCallback.cleanup_expired!
    end
  end
end
