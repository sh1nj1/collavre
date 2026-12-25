# frozen_string_literal: true

module Collavre
  module AgentRuntime
    extend ActiveSupport::Concern

    WATCHED = AgentRuntimeState::FIELDS + %w[llm_vendor]

    included do
      has_one :agent_runtime_state, class_name: "Collavre::AgentRuntimeState", foreign_key: :user_id
      after_save :sync_agent_runtime, if: -> { saved_changes.keys.intersect?(WATCHED) }
    end

    AgentRuntimeState::FIELDS.each do |field|
      define_method(field) do
        state = runtime_read_source unless will_save_change_to_attribute?(field)
        state ? state[field] : self[field]
      end
    end

    def quota_retry_exhausted?
      !!quota_retry_exhausted
    end

    AgentLiveness::STATUSES.each_key do |status|
      define_method("endpoint_health_#{status}?") { endpoint_health_status == status.to_s }
    end

    # Inline login and configuration invalidation intentionally bypass callbacks.
    def update_columns(attributes)
      return super unless attributes.keys.map(&:to_s).intersect?(WATCHED)

      self.class.transaction do
        super.tap { |updated| sync_agent_runtime if updated }
      end
    end

    private

    def runtime_read_source
      agent_runtime_state if persisted? && ai_user? && AgentRuntimeState.read_enabled?
    end

    def sync_agent_runtime
      AgentRuntimeState.sync!(id)
      association(:agent_runtime_state).reset
    end
  end
end
