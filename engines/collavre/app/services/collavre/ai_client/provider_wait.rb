# frozen_string_literal: true

module Collavre
  class AiClient
    module ProviderWait
      # Prompt assembly (notably closure_tree) can turn a query-scoped
      # checkout into a permanent lease. Return it before suspending this
      # job, including after callbacks that can acquire a fresh lease.
      def self.release_connection
        return unless Fiber.scheduler && Current.agent_lifecycle

        pool = ApplicationRecord.connection_pool
        connection = pool.active_connection?
        pool.release_connection if connection && !connection.transaction_open?
      end
    end
  end
end
