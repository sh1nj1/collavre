require "test_helper"

class ProfileSubscriptionUsageTest < ActionDispatch::IntegrationTest
  test "only active owned gateways show current percentages and reset times" do
    owner = users(:two)
    sign_in_as(owner, password: "password")
    usage = {
      "collectedAt" => Time.current.iso8601,
      "claude" => { "fiveHour" => { "remaining" => 0, "resetsAt" => 1.hour.from_now.iso8601 } },
      "codex" => { "weekly" => { "remaining" => 100 } }
    }
    create_gateway(owner, "Personal", usage)
    create_gateway(users(:one), "Other", usage)
    create_gateway(owner, "Inactive", usage, active: false)

    get collavre.user_path(owner)
    assert_response :success
    assert_select ".subscription-usage", count: 1 do
      assert_select "h3", count: 0
      assert_select "small", count: 1
      assert_select "progress[value='0'][max='100']"
      assert_select "progress[value='100'][max='100']"
      assert_select ".subscription-period small", count: 1
      assert_select ".subscription-unavailable", count: 2
    end

    travel 31.minutes do
      get collavre.user_path(owner)
      assert_select ".subscription-usage progress", count: 0
      assert_select ".subscription-unavailable", count: 4
    end
  end

  test "the agent avatar popup shows its engine's limits to the gateway owner only" do
    owner = users(:two)
    usage = {
      "collectedAt" => Time.current.iso8601,
      "claude" => { "fiveHour" => { "remaining" => 75 } },
      "codex" => { "weekly" => { "remaining" => 59, "resetsAt" => 1.day.from_now.iso8601 } }
    }
    agent = users(:ai_bot)
    agent.update!(created_by_id: owner.id, llm_vendor: "cli_proxy", llm_model: "paperclip/codex_local",
                  agent_gateway: create_gateway(owner, "Personal", usage))

    sign_in_as(owner, password: "password")
    get collavre.user_agent_model_path(agent)
    assert_response :success
    assert_select ".subscription-usage h4", text: "Codex", count: 1
    assert_select ".subscription-usage progress[value='59']", count: 1
    assert_select ".subscription-usage progress", count: 1
    assert_select ".subscription-unavailable", count: 1

    agent.update!(llm_model: "paperclip/codex_custom")
    get collavre.user_agent_model_path(agent)
    assert_select ".subscription-usage", count: 0

    agent.update_columns(llm_model: "paperclip/codex_local", created_by_id: users(:one).id)
    sign_in_as(users(:one), password: "password")
    get collavre.user_agent_model_path(agent)
    assert_response :success
    assert_select ".subscription-usage", count: 0

    agent.update_columns(llm_vendor: "openai", agent_gateway_id: nil)
    get collavre.user_agent_model_path(agent)
    assert_response :success
    assert_select ".subscription-usage", count: 0
  end

  private

  def create_gateway(owner, name, usage, active: true)
    owner.owned_agent_gateways.create!(
      name: name, active: active, base_url: "https://proxy.example.com", admin_key: "secret",
      completion_key: "completion", identity_secret: "i" * 32, workspace_mode: :per_user,
      runtime_manifest: { "subscriptionUsage" => usage }, runtime_reported_at: Time.current
    )
  end
end
