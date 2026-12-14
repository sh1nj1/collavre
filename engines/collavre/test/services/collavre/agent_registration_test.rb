# frozen_string_literal: true

require "test_helper"

class Collavre::AgentRegistrationTest < ActiveSupport::TestCase
  setup do
    @owner = users(:one)
  end

  def gateway(owner: @owner, **attrs)
    Collavre::AgentGateway.create!({ owner: owner, name: "GW #{SecureRandom.hex(2)}", base_url: "https://proxy.example.com",
                                     admin_key: "admin", completion_key: "completion" }.merge(attrs))
  end

  def register(attributes, **options)
    registration = Collavre::AgentRegistration.new(owner: @owner, attributes: attributes, **options)
    [ registration.call, registration ]
  end

  def with_env(values)
    original = values.keys.to_h { |key| [ key, ENV[key] ] }
    values.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    yield
  ensure
    original.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end

  test "a name alone registers a working agent with defaults" do
    with_env("COLLAVRE_DEFAULT_LLM_VENDOR" => nil, "COLLAVRE_DEFAULT_LLM_MODEL" => nil) do
      saved, registration = register({ name: " Code Reviewer " })
      agent = registration.agent

      assert saved
      assert_equal "Code Reviewer", agent.name
      assert_equal "code_reviewer@ai.local", agent.email
      assert_equal @owner.id, agent.created_by_id
      assert_equal Collavre::AiClient::SYSTEM_INSTRUCTIONS, agent.system_prompt
      assert_equal Collavre::AgentRegistration::AUTO_TRIGGER, agent.routing_expression
      assert_equal [ "google", "gemini-3.5-flash-lite" ], [ agent.llm_vendor, agent.llm_model ]
      assert_empty agent.tools
      refute agent.searchable?
      assert agent.email_verified_at
      assert Collavre::Contact.exists?(user: @owner, contact_user: agent)
      assert Collavre::LlmModel.exists?(llm_vendor: "google", name: "gemini-3.5-flash-lite")
      assert_nil registration.shared_creative_id
    end
  end

  test "the system default provider follows the environment and maps gemini to google" do
    with_env("COLLAVRE_DEFAULT_LLM_VENDOR" => " Gemini ", "COLLAVRE_DEFAULT_LLM_MODEL" => "custom-model") do
      assert_equal({ llm_vendor: "google", llm_model: "custom-model", agent_gateway: nil },
                   Collavre::AgentRegistration.llm_defaults(@owner))
    end
    with_env("COLLAVRE_DEFAULT_LLM_VENDOR" => "anthropic") do
      assert_equal "anthropic", Collavre::AgentRegistration.llm_defaults(@owner)[:llm_vendor]
    end
  end

  test "a gateway being set up wins over everything else" do
    gw = gateway
    assert_equal({ llm_vendor: "cli_proxy", llm_model: "paperclip/claude_local", agent_gateway: gw },
                 Collavre::AgentRegistration.llm_defaults(@owner, gateway: gw))
  end

  test "defaults reuse the gateway and model of the owner's latest usable CLI Proxy agent" do
    working = gateway(identity_secret: "i" * 32)
    saved, first = register({ name: "First", llm_vendor: "cli_proxy", llm_model: "paperclip/codex_local", agent_gateway: working })
    assert saved, first.agent.errors.full_messages.to_sentence

    retired = gateway(identity_secret: "i" * 32)
    saved, second = register({ name: "Second", llm_vendor: "cli_proxy", llm_model: "paperclip/claude_local", agent_gateway: retired })
    assert saved, second.agent.errors.full_messages.to_sentence
    retired.update_columns(active: false)

    assert_equal({ llm_vendor: "cli_proxy", llm_model: "paperclip/codex_local", agent_gateway: working },
                 Collavre::AgentRegistration.llm_defaults(@owner))

    saved, third = register({ name: "Third" })
    assert saved, third.agent.errors.full_messages.to_sentence
    assert_equal [ "cli_proxy", "paperclip/codex_local", working.id ],
                 [ third.agent.llm_vendor, third.agent.llm_model, third.agent.agent_gateway_id ]

    first.agent.update_columns(llm_model: nil)
    third.agent.update_columns(llm_model: "")
    assert_equal "google", Collavre::AgentRegistration.llm_defaults(@owner)[:llm_vendor]
  end

  test "a gateway that cannot take a second agent is not reused" do
    single = gateway
    saved, only = register({ name: "Only", llm_vendor: "cli_proxy", llm_model: "paperclip/claude_local", agent_gateway: single })
    assert saved, only.agent.errors.full_messages.to_sentence

    assert_equal "google", Collavre::AgentRegistration.llm_defaults(@owner)[:llm_vendor]
    assert register({ name: "Next" }).first
  end

  test "generated ids fall back for non-ASCII names and avoid taken ones" do
    assert_equal "agent", Collavre::AgentRegistration.generate_id("리뷰어")
    assert_equal "agent", Collavre::AgentRegistration.generate_id(nil)

    register({ name: "리뷰어" })
    assert_match(/\Aagent_\h{4}\z/, Collavre::AgentRegistration.generate_id("리뷰어"))
    saved, again = register({ name: "리뷰어" })
    assert saved
    assert_match(/\Aagent_\h{4}@ai\.local\z/, again.agent.email)
  end

  test "explicit settings are kept as given" do
    saved, registration = register(
      { "name" => "Custom", "ai_id" => " My_Bot ", "system_prompt" => "Be brief.", "routing_expression" => "",
        "llm_vendor" => "openai", "llm_model" => "gpt-5", "llm_api_key" => "sk-own", "gateway_url" => "https://api.example.test/v1",
        "tools" => [ "", "creative_retrieval_service" ], "searchable" => "true", "agent_conf" => "context:\n  chat_history: 5\n",
        "reasoning_effort" => "high", "codex_fast_mode" => "1" }
    )
    agent = registration.agent

    assert saved, agent.errors.full_messages.to_sentence
    assert_equal "my_bot@ai.local", agent.email
    assert_equal "Be brief.", agent.system_prompt
    assert_equal "", agent.routing_expression
    assert_equal [ "openai", "gpt-5", "sk-own" ], [ agent.llm_vendor, agent.llm_model, agent.llm_api_key ]
    assert_equal "https://api.example.test/v1", agent.gateway_url
    assert_equal [ "creative_retrieval_service" ], agent.tools
    assert agent.searchable?
    assert_equal 5, agent.chat_history_limit
    assert_equal "high", agent.reasoning_effort
    assert agent.codex_fast_mode?
  end

  test "shares the agent on a creative the owner administers" do
    creative = Collavre::Creative.create!(user: @owner, description: "Project")
    saved, registration = register({ name: "Sharer" }, creative_id: creative.id)

    assert saved
    assert_equal creative.id, registration.shared_creative_id
    share = Collavre::CreativeShare.find_by!(creative: creative, user: registration.agent)
    assert_equal "feedback", share.permission
    assert_equal @owner, share.shared_by
  end

  test "does not share on a missing creative or one the owner cannot administer" do
    foreign = Collavre::Creative.create!(user: users(:two), description: "Not mine")

    [ foreign.id, 0 ].each_with_index do |creative_id, index|
      saved, registration = register({ name: "Outsider #{index}" }, creative_id: creative_id)
      assert saved
      assert_nil registration.shared_creative_id
      refute Collavre::CreativeShare.exists?(user: registration.agent)
    end
  end

  test "a failed save reports errors and leaves nothing behind" do
    events = []
    subscriber = ActiveSupport::Notifications.subscribe(Collavre::OnboardingNotices::AI_AGENT_CREATED) { |*args| events << args }

    assert_no_difference [ "Collavre::User.count", "Collavre::Contact.count", "Collavre::LlmModel.count" ] do
      saved, registration = register({ name: "" })
      refute saved
      assert registration.agent.errors[:name].any?
    end
    assert_empty events
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  test "announces the new agent to onboarding after commit" do
    events = []
    subscriber = ActiveSupport::Notifications.subscribe(Collavre::OnboardingNotices::AI_AGENT_CREATED) do |*, payload|
      events << payload
    end

    _, registration = register({ name: "Announced" })

    assert_equal [ { user: @owner, agent: registration.agent } ], events
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end
end
