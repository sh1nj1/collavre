require "test_helper"

module Collavre
  class AgentRuntimeStateTest < ActiveSupport::TestCase
    setup do
      @agent = users(:ai_bot)
      users(:channel_bot).update!(llm_vendor: "google")
      AgentRuntimeRollout.backfill(batch_size: 2)
    end

    test "only agents get a row and deleting the user cascades" do
      user = User.create!(name: "Runtime", email: "runtime@example.test", password: SecureRandom.hex(24))
      assert_nil user.agent_runtime_state
      user.update!(llm_vendor: "google")
      assert_equal 0, user.agent_runtime_state.quota_retry_count
      assert_predicate user.agent_runtime_state, :endpoint_health_unknown?
      user.update_columns(llm_vendor: " ")
      assert_nil user.agent_runtime_state
      user.update!(llm_vendor: "google")
      assert_difference("AgentRuntimeState.count", -1) { user.destroy! }
    end

    test "stale snapshots cannot overwrite other fields and rollback undoes both writes" do
      stale = User.find(@agent.id)
      @agent.update_columns(endpoint_health_status: :online, endpoint_health_checked_at: Time.current)
      stale.update!(quota_retry_count: 2)
      assert_predicate stale.agent_runtime_state, :endpoint_health_online?
      User.transaction(requires_new: true) do
        stale.update!(quota_retry_count: 3)
        assert_equal 3, stale.agent_runtime_state.quota_retry_count
        raise ActiveRecord::Rollback
      end
      assert_equal 2, stale.reload[:quota_retry_count]
      assert_equal 2, stale.agent_runtime_state.quota_retry_count
    end

    test "backfill preserves existing values and validation blocks cutover on drift" do
      @agent.agent_runtime_state.update!(endpoint_health_error: "newer")
      users(:channel_bot).agent_runtime_state.delete
      assert_equal 1, AgentRuntimeRollout.verify[:missing]
      AgentRuntimeRollout.backfill
      assert_equal({ missing: 0, duplicate: 0, different: 1, unexpected: 0 }, AgentRuntimeRollout.verify)
      assert_raises(RuntimeError) { AgentRuntimeRollout.switch_reads!(true) }
      assert_equal "newer", @agent.reload.agent_runtime_state.endpoint_health_error
      AgentRuntimeState.create!(user: users(:one))
      assert_equal 1, AgentRuntimeRollout.verify[:unexpected]
    end

    test "verified cutover and rollback change predicates and preserve dual writes" do
      AgentRuntimeRollout.switch_reads!(true)
      Current.runtime_reads = nil
      @agent.agent_runtime_state.update!(quota_retry_exhausted: true, endpoint_health_status: :online)
      assert_predicate @agent, :endpoint_health_online?
      assert_predicate @agent, :quota_retry_exhausted?
      @agent.endpoint_health_status = :offline
      assert_predicate @agent, :endpoint_health_offline?
      AgentRuntimeRollout.switch_reads!(false)
      assert_not @agent.quota_retry_exhausted?
      @agent.save!
      assert_predicate @agent.agent_runtime_state, :endpoint_health_offline?
      assert AgentRuntimeRollout.verify.values.all?(&:zero?)
    end

    test "candidate lists load agent states once" do
      Current.runtime_reads = true
      agents = User.ai_agents.to_a
      assert_operator agents.size, :>=, 2
      assert_queries_match(/FROM "agent_runtime_states"/, count: 1) do
        Orchestration::CandidateFilter.new.call(agents)
      end
    end
  end
end
