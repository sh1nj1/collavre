# frozen_string_literal: true

require "test_helper"
require "webmock/minitest"

class Collavre::ProviderLoginTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @agent = users(:ai_bot)
  end

  def first_setup_reply
    inbox = Collavre::Creative.inbox_for(@user)
    agent = Collavre::Kollavy.seed!
    topic = inbox.topics.find_by!(primary_agent: agent)
    comment = inbox.comments.create!(topic: topic, user: @user, content: "Hello", skip_dispatch: true)
    Collavre::IntegrationSettings.stub(:fetch, nil) do
      Collavre::AiClient.stub(:new, ->(*) { flunk "no completion before setup" }) do
        perform_enqueued_jobs(only: Collavre::AiAgentJob) do
          Collavre::Orchestration::AgentOrchestrator.dispatch("comment_created", comment.dispatch_payload)
        end
      end
    end
    topic.comments.where(user: agent).last
  end

  test "the first human message in a seeded Inbox reaches setup without contacting a provider" do
    reply = first_setup_reply
    assert reply
    assert reply.task.done?
    assert reply.task.trigger_event_payload.dig("engine_login", "retryable")
    assert Collavre::CliProxy::InlineLogin.new(reply, @user).manageable?
  end

  test "a configured model survives re-seeding" do
    agent = Collavre::Kollavy.seed!
    agent.update!(llm_api_key: "local-key", llm_model: "installed-model")
    assert_equal "installed-model", Collavre::Kollavy.seed!.llm_model
  end

  test "inline model selection survives repeated seeds without an individual key or endpoint" do
    reply = first_setup_reply
    Collavre::IntegrationSettings.stub(:fetch, nil) do
      Collavre::CliProxy::InlineLogin.new(reply, @user).save_provider!(llm_model: "chosen", llm_api_key: nil)
    end
    2.times { assert_equal "chosen", Collavre::Kollavy.seed!.llm_model }
  end

  test "the probe uses the submitted OpenAI endpoint without forwarding stored credentials" do
    Collavre::Current.user = @user
    @agent.assign_attributes(llm_vendor: "openai", llm_api_key: "previous")
    login = Collavre::ProviderLogin.new(@agent)
    url = "https://example.org/v1"
    request = stub_request(:post, "#{url}/chat/completions").with(headers: { "Authorization" => "Bearer local-gateway" })
      .to_return(headers: { "Content-Type" => "application/json" }, body: {
        model: "local", choices: [ { message: { role: "assistant", content: "OK" }, finish_reason: "stop" } ]
      }.to_json)
    attributes = login.verified_attributes(model: "local", secret: "", base_url: url)
    assert_requested request, times: 1
    assert_equal({ llm_model: "local", llm_api_key: nil, gateway_url: url }, attributes)
    stub_request(:post, "#{url}/chat/completions").to_return(status: 401, body: "invalid")
    assert_nil login.verified_attributes(model: "local", secret: "invalid", base_url: url)
  end

  test "the probe pins endpoints by the agent's owner, not by the configuring user" do
    url = "http://127.0.0.1:11434/v1"
    request = stub_request(:post, "#{url}/chat/completions")
      .to_return(headers: { "Content-Type" => "application/json" }, body: {
        model: "local", choices: [ { message: { role: "assistant", content: "OK" }, finish_reason: "stop" } ]
      }.to_json)
    @user.update!(system_admin: true)
    Collavre::Current.user = @user
    @agent.assign_attributes(llm_vendor: "openai", creator: users(:two))
    login = Collavre::ProviderLogin.new(@agent)
    assert_nil login.verified_attributes(model: "local", secret: "", base_url: url)
    assert_not_requested request

    [ @user, nil ].each do |creator|
      @agent.creator = creator
      assert_equal url, login.verified_attributes(model: "local", secret: "", base_url: url)&.fetch(:gateway_url)
    end
  end

  test "Typesafe checks its judge endpoint without a chat completion" do
    Collavre::Current.user = @user
    @agent.llm_vendor = "typesafe"
    url = "https://example.org"
    request = stub_request(:post, "#{url}/v1/systemone").with(headers: { "Authorization" => "Bearer judge-key" })
      .to_return(headers: { "Content-Type" => "application/json" }, body: { answers: { ok: { noul: 1.0 } } }.to_json)
    attributes = Collavre::ProviderLogin.new(@agent).verified_attributes(model: "judge", secret: "judge-key", base_url: url)
    assert_requested request, times: 1
    assert_equal url, attributes[:gateway_url]
  end

  test "only direct human requests can reach setup when offline" do
    context = { "event_name" => "comment_created", "sender" => { "is_ai" => false }, "comment" => { "id" => 1 } }
    @agent.endpoint_health_error = "authentication_failed"
    refute Collavre::ProviderLogin.setup_turn?(@agent, context)
    context["chat"] = { "mentioned_users" => [ { "id" => @agent.id } ] }
    assert Collavre::ProviderLogin.setup_turn?(@agent, context)
    %w[keep_loop_generation loop_instruction rule_loop_turn].each do |marker|
      refute Collavre::ProviderLogin.setup_turn?(@agent, context.deep_merge("comment" => { marker => 1 })), marker
    end
    context["sender"]["is_ai"] = true
    refute Collavre::ProviderLogin.setup_turn?(@agent, context)
  end

  test "shared credentials and keyless custom gateways need no setup" do
    Collavre::IntegrationSettings.stub(:fetch, "shared") do
      %w[google gemini anthropic openai].each do |vendor|
        @agent.llm_vendor = vendor
        refute Collavre::ProviderLogin.new(@agent).needs_setup?
      end
    end
    @agent.gateway_url = "http://localhost:1234/v1"
    Collavre::IntegrationSettings.stub(:fetch, nil) do
      refute Collavre::ProviderLogin.new(@agent).needs_setup?
    end
  end

  test "invalid models and endpoint credentials never reach the probe" do
    @agent.llm_vendor = "typesafe"
    login = Collavre::ProviderLogin.new(@agent)
    assert login.needs_setup?
    assert_nil login.verified_attributes(model: "", secret: "key", base_url: nil)
    assert_nil login.verified_attributes(model: "claude-code", secret: "key", base_url: nil)
    assert_nil login.verified_attributes(model: "model", secret: "key", base_url: "https://user:secret@example.com")
    assert_nil login.verified_attributes(model: "model", secret: "key", base_url: "bad url")
  end
end
