# frozen_string_literal: true

module Collavre
  class AgentRuntimeState < ApplicationRecord
    self.table_name = "agent_runtime_states"

    FIELDS = %w[quota_blocked_until quota_retry_count quota_retry_exhausted quota_rechecked_at
                quota_probe_task_id quota_probe_generation endpoint_health_checked_at
                endpoint_health_error endpoint_health_status].freeze
    READ_KEY = "read_agent_runtime_states"

    belongs_to :user, class_name: "Collavre::User"
    enum :endpoint_health_status, AgentLiveness::STATUSES, prefix: :endpoint_health

    def self.read_enabled?
      if Current.runtime_reads.nil?
        Current.runtime_reads = SystemSetting.cached_value(READ_KEY, "false") == "true"
      end
      Current.runtime_reads
    end

    def self.preload_for(users)
      return unless read_enabled?

      agents = users.select(&:ai_user?)
      ActiveRecord::Associations::Preloader.new(records: agents, associations: :agent_runtime_state).call
    end

    # The caller has just written the user row and still holds its write lock.
    # Read the persisted snapshot so a stale instance cannot undo a concurrent probe.
    def self.sync!(user_id)
      user = User.select(:id, :llm_vendor, *FIELDS).find(user_id)
      if user.ai_user?
        upsert(snapshot(user), unique_by: :user_id)
      else
        where(user_id: user_id).delete_all
      end
    end

    def self.snapshot(user)
      user.attributes.slice(*FIELDS).merge("user_id" => user.id)
    end
  end
end
