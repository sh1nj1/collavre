# frozen_string_literal: true

require "test_helper"
require "webmock/minitest"

# Runs the real RubyLLM/Faraday stack against a stubbed CLI proxy, so the
# classification sees the same error objects a production turn does.
class ProviderCapacityTest < ActiveSupport::TestCase
  PROXY = "https://proxy.example.com"
  CAPACITY = "Selected model is at capacity. Please try a different model."
  Capacity = Collavre::AiClient::ProviderCapacity

  setup do
    owner = users(:one)
    gateway = Collavre::AgentGateway.create!(owner: owner, name: "Capacity proxy", base_url: PROXY, admin_key: "admin",
                                             completion_key: "completion", identity_secret: "i" * 32)
    @agent = Collavre::User.create!(
      name: "Capacity agent", email: "capacity-agent-#{SecureRandom.hex(3)}@ai.local", password: SecureRandom.hex(24),
      system_prompt: "Help", llm_vendor: "cli_proxy", llm_model: "paperclip/codex_local",
      created_by_id: owner.id, agent_gateway: gateway
    )
  end

  def proxy_client(suspend: true)
    Collavre::AiClient.new(vendor: "cli_proxy", model: @agent.llm_model, system_prompt: "Help",
                           context: { user: @agent, suspend_on_provider_capacity: suspend }, log_interactions: false)
  end

  def stream_error(error)
    stub_request(:post, "#{PROXY}/v1/chat/completions").to_return(
      status: 200, body: "data: #{{ 'error' => error }.to_json}\n\n", headers: { "Content-Type" => "text/event-stream" }
    )
  end

  def chat(client)
    deltas = []
    result = client.chat([ { role: "user", text: "hi" } ]) { |delta| deltas << delta }
    [ result, deltas.join ]
  end

  test "a streamed transient upstream envelope is an external capacity limit, asked once" do
    stub = stream_error("message" => CAPACITY, "type" => "rate_limit_exceeded", "code" => "rate_limit_exceeded")

    assert_raises(Collavre::ProviderCapacityError) { chat(proxy_client) }
    assert_requested stub, times: 1
  end

  test "callers that do not opt in keep the AI Error result" do
    stream_error("message" => CAPACITY, "type" => "rate_limit_exceeded", "code" => "rate_limit_exceeded")

    result, streamed = chat(proxy_client(suspend: false))
    assert_nil result
    assert_includes streamed, "AI Error"
  end

  test "an internal proxy failure is not mistaken for provider capacity" do
    stub_request(:post, "#{PROXY}/v1/chat/completions").to_return(
      status: 500, body: { "error" => { "message" => "spawn codex ENOENT", "type" => "server_error" } }.to_json,
      headers: { "Content-Type" => "application/json" }
    )

    result, streamed = chat(proxy_client)
    assert_nil result
    assert_includes streamed, "AI Error"
  end

  test "provider overload is transient for any vendor, through RubyLLM's wrapping" do
    overloaded = RubyLLM::OverloadedError.new("Overloaded")
    wrapped = begin
      begin
        raise overloaded
      rescue RubyLLM::Error
        raise StandardError, "stream failed"
      end
    rescue StandardError => e
      e
    end

    assert Capacity.transient?(wrapped, vendor: "anthropic")
    assert Capacity.transient?(StandardError.new("We're currently experiencing high demand"), vendor: "openai")
  end

  test "billing and exhausted quota are never retried as capacity" do
    assert_not Capacity.transient?(RubyLLM::RateLimitError.new("You exceeded your current quota"), vendor: "openai")
    assert_not Capacity.transient?(RubyLLM::RateLimitError.new("insufficient_quota"), vendor: "openai")
    assert_not Capacity.transient?(StandardError.new("Server overloaded: check your billing"), vendor: "openai")
  end

  test "an unrelated failure is not capacity" do
    assert_not Capacity.transient?(StandardError.new("connection reset"), vendor: "cli_proxy")
  end

  test "a malformed error never crashes the error path" do
    broken = StandardError.new("boom")
    broken.define_singleton_method(:message) { raise "unreadable" }

    assert_not Capacity.transient?(broken, vendor: "cli_proxy")
  end
end
