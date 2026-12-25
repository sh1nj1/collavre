# frozen_string_literal: true

module Collavre
  class AgentRuntimeRollout
    def self.backfill(batch_size: 500)
      User.ai_agents.in_batches(of: batch_size) do |batch|
        User.transaction do
          agents = batch.select(:id, :llm_vendor, *AgentRuntimeState::FIELDS).order(:id).lock
          rows = agents.select(&:ai_user?).map { |agent| AgentRuntimeState.snapshot(agent) }
          AgentRuntimeState.insert_all(rows, unique_by: :user_id)
        end
      end
    end

    # Compare both sides in one statement per batch, including NULL transitions.
    def self.verify
      counts = { missing: 0, duplicate: 0, different: 0, unexpected: 0 }
      counts[:duplicate] = AgentRuntimeState.group(:user_id).having("COUNT(*) > 1").count.size
      differences = AgentRuntimeState::FIELDS.map do |field|
        User.arel_table[field].is_distinct_from(AgentRuntimeState.arel_table[field])
      end
      mismatch = Arel::Nodes::Case.new.when(differences.reduce(:or)).then(1).else(0)
      User.in_batches do |batch|
        rows = batch.left_joins(:agent_runtime_state).pluck(:llm_vendor, "agent_runtime_states.user_id", mismatch)
        rows.each do |vendor, user_id, differs|
          issue = discrepancy(vendor, user_id, differs)
          counts[issue] += 1 if issue
        end
      end
      counts
    end

    def self.discrepancy(vendor, user_id, differs)
      return :unexpected if vendor.blank? && user_id
      return :missing if vendor.present? && user_id.nil?
      :different if user_id && differs == 1
    end
    private_class_method :discrepancy

    def self.switch_reads!(enabled)
      if enabled
        counts = verify
        raise "Agent runtime verification failed: #{counts}" unless counts.values.all?(&:zero?)
      end
      SystemSetting.find_or_initialize_by(key: AgentRuntimeState::READ_KEY).update!(value: enabled.to_s)
      Current.runtime_reads = enabled
    end
  end
end
