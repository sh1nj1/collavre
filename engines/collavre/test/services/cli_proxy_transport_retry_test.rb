# frozen_string_literal: true

require "test_helper"
require "webmock/minitest"

# Runs the real RubyLLM/Faraday stack against a stubbed proxy, because the
# replay happens inside RubyLLM's retry middleware, below anything a fake
# conversation can observe.
class CliProxyTransportRetryTest < ActiveSupport::TestCase
  PROXY = "https://proxy.example.com"
  SESSION_CAP = "Claude run failed: subtype=success: You've hit your 5-hour limit · resets 4:10am (Asia/Seoul)"

  setup do
    owner = users(:one)
    gateway = Collavre::AgentGateway.create!(owner: owner, name: "Retry proxy", base_url: PROXY, admin_key: "admin",
                                             completion_key: "completion", identity_secret: "i" * 32)
    @agent = Collavre::User.create!(
      name: "Retry agent", email: "retry-agent-#{SecureRandom.hex(3)}@ai.local", password: SecureRandom.hex(24),
      system_prompt: "Help", llm_vendor: "cli_proxy", llm_model: "paperclip/claude_local",
      created_by_id: owner.id, agent_gateway: gateway
    )
  end

  def chat(client)
    client.chat([ { role: "user", text: "hi" } ]) { |_delta| }
  end

  def proxy_client
    Collavre::AiClient.new(vendor: "cli_proxy", model: @agent.llm_model, system_prompt: "Help",
                           context: { user: @agent }, log_interactions: false)
  end

  def quota_envelope
    { "error" => { "message" => SESSION_CAP, "type" => "insufficient_quota", "code" => "insufficient_quota" } }
  end

  test "a session cap answered with HTTP 429 reaches the proxy once and suspends for quota" do
    stub = stub_request(:post, "#{PROXY}/v1/chat/completions").to_return(
      status: 429, body: quota_envelope.to_json, headers: { "Content-Type" => "application/json" }
    )

    travel_to(Time.utc(2026, 12, 2, 16, 52)) do
      error = assert_raises(Collavre::Quota::ExceededError) { chat(proxy_client) }
      assert_equal Time.utc(2026, 12, 2, 19, 10), error.reset_at
    end
    assert_requested stub, times: 1
  end

  test "a session cap sent as a streamed error envelope reaches the proxy once" do
    stub = stub_request(:post, "#{PROXY}/v1/chat/completions").to_return(
      status: 200, body: "data: #{quota_envelope.to_json}\n\n", headers: { "Content-Type" => "text/event-stream" }
    )

    travel_to(Time.utc(2026, 12, 2, 16, 52)) do
      error = assert_raises(Collavre::Quota::ExceededError) { chat(proxy_client) }
      assert_equal Time.utc(2026, 12, 2, 19, 10), error.reset_at
    end
    assert_requested stub, times: 1
  end

  test "a transient proxy failure is not replayed as a second CLI run" do
    stub = stub_request(:post, "#{PROXY}/v1/chat/completions").to_return(
      status: 503, body: { "error" => { "message" => "upstream unavailable" } }.to_json,
      headers: { "Content-Type" => "application/json" }
    )

    assert_nil chat(proxy_client)
    assert_requested stub, times: 1
  end

  test "a direct model API keeps RubyLLM's transport retries" do
    stub = stub_request(:post, "https://api.example.com/v1/chat/completions").to_return(
      status: 503, body: { "error" => { "message" => "upstream unavailable" } }.to_json,
      headers: { "Content-Type" => "application/json" }
    )
    client = Collavre::AiClient.new(vendor: "openai", model: "gpt-test", system_prompt: "Help", llm_api_key: "key",
                                    gateway_url: "https://api.example.com/v1", log_interactions: false)

    assert_nil chat(client)
    assert_requested stub, times: RubyLLM.config.max_retries + 1
  end
end
