# frozen_string_literal: true

require "test_helper"

class Collavre::AgentRegistrationTest < ActiveSupport::TestCase
  include ActionCable::TestHelper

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

  test "registration pins the agent only in a dedicated ordinary inbox topic" do
    inbox = @owner.inbox_creative
    saved, registration = register({ name: "Helper" })
    assert saved
    agent = registration.agent
    topic = inbox.topics.find_by!(name: "Helper")
    assert_equal @owner, topic.user
    assert_nil topic.parent_topic_id
    assert_nil topic.session_id
    assert_equal agent, topic.primary_agent
    assert Collavre::CreativeShare.find_by!(creative: inbox, user: agent).feedback?
    agent.update!(endpoint_health_status: :online, endpoint_health_checked_at: Time.current)
    context = { "event_name" => "comment_created", "creative" => { "id" => inbox.id } }
    match = ->(thread) { Collavre::Orchestration::Matcher.new(context.merge("topic" => { "id" => thread.id })).match }
    assert_equal [ agent ], match.call(topic)
    refute_includes match.call(inbox.main_topic), agent
  end

  test "the new inbox topic is announced without stealing the owner's topic selection" do
    inbox = @owner.inbox_creative
    stream = Collavre::TopicsChannel.broadcasting_for(inbox)
    created = capture_broadcasts(stream) { assert register({ name: "Helper" }).first }
                .select { |message| message["action"] == "created" }
    assert_equal [ inbox.topics.find_by!(name: "Helper").id ], created.map { |message| message.dig("topic", "id") }
    refute created.first.key?("user_id")
  end

  test "duplicate and reserved names never take over existing inbox topics" do
    inbox = @owner.inbox_creative
    %w[Main Main System History].zip([ "Main (2)", "Main (3)", "System (2)", "History (2)" ]).each do |name, expected|
      saved, registration = register({ name: name })
      assert saved
      assert_equal registration.agent, inbox.topics.find_by!(name: expected).primary_agent
    end
    assert_nil inbox.main_topic.primary_agent
  end

  test "the system default provider follows the environment and maps gemini to google" do
    with_env("COLLAVRE_DEFAULT_LLM_VENDOR" => " Gemini ", "COLLAVRE_DEFAULT_LLM_MODEL" => "custom-model") do
      assert_equal({ llm_vendor: "google", llm_model: "custom-model", agent_gateway: nil },
                   Collavre::AgentRegistration.system_llm_defaults)
    end
    with_env("COLLAVRE_DEFAULT_LLM_VENDOR" => "anthropic") do
      assert_equal "anthropic", Collavre::AgentRegistration.system_llm_defaults[:llm_vendor]
    end
  end

  test "defaults are CLI Proxy even before the owner has a gateway" do
    gateway(owner: users(:two))
    gateway(active: false)
    gateway(completion_key: nil)

    assert_equal({ llm_vendor: "cli_proxy", llm_model: "paperclip/claude_local", agent_gateway: nil },
                 Collavre::AgentRegistration.llm_defaults(@owner))
  end

  test "a gateway being set up wins over everything else" do
    gateway(name: "A idle")
    gw = gateway(name: "B setup")
    assert_equal({ llm_vendor: "cli_proxy", llm_model: "paperclip/claude_local", agent_gateway: gw },
                 Collavre::AgentRegistration.llm_defaults(@owner, gateway: gw))
  end

  test "defaults pick the usable gateway serving the fewest agents" do
    busy = gateway(name: "A busy", identity_secret: "i" * 32)
    quiet = gateway(name: "B quiet", identity_secret: "i" * 32)
    2.times do |index|
      saved, on_busy = register({ name: "Busy #{index}", llm_vendor: "cli_proxy", llm_model: "paperclip/claude_local", agent_gateway: busy })
      assert saved, on_busy.agent.errors.full_messages.to_sentence
    end
    saved, on_quiet = register({ name: "Quiet", llm_vendor: "cli_proxy", llm_model: "paperclip/codex_local", agent_gateway: quiet })
    assert saved, on_quiet.agent.errors.full_messages.to_sentence

    # The engine of the gateway's newest agent is reused.
    assert_equal({ llm_vendor: "cli_proxy", llm_model: "paperclip/codex_local", agent_gateway: quiet },
                 Collavre::AgentRegistration.llm_defaults(@owner))

    saved, auto = register({ name: "Auto" })
    assert saved, auto.agent.errors.full_messages.to_sentence
    assert_equal [ "cli_proxy", "paperclip/codex_local", quiet.id ],
                 [ auto.agent.llm_vendor, auto.agent.llm_model, auto.agent.agent_gateway_id ]

    # quiet now serves as many agents as busy: the tie keeps name order.
    assert_equal busy, Collavre::AgentRegistration.llm_defaults(@owner)[:agent_gateway]

    empty = gateway(name: "C empty")
    assert_equal({ llm_vendor: "cli_proxy", llm_model: "paperclip/claude_local", agent_gateway: empty },
                 Collavre::AgentRegistration.llm_defaults(@owner))

    on_quiet.agent.update_columns(llm_model: "")
    auto.agent.update_columns(llm_model: nil)
    assert_equal "paperclip/claude_local", Collavre::AgentRegistration.llm_defaults(@owner, gateway: quiet)[:llm_model]
  end

  test "a gateway that cannot take another agent is skipped" do
    single = gateway(name: "A single")
    gateway(name: "B per user", workspace_mode: :per_user, identity_secret: "i" * 32).update_columns(identity_secret: nil)
    saved, only = register({ name: "Only" })
    assert saved, only.agent.errors.full_messages.to_sentence
    assert_equal single, only.agent.agent_gateway

    with_env("COLLAVRE_DEFAULT_LLM_VENDOR" => nil, "COLLAVRE_DEFAULT_LLM_MODEL" => nil) do
      assert_nil Collavre::AgentRegistration.llm_defaults(@owner)[:agent_gateway]
      saved, nxt = register({ name: "Next" })
      assert saved, nxt.agent.errors.full_messages.to_sentence
      assert_equal [ "google", nil ], [ nxt.agent.llm_vendor, nxt.agent.agent_gateway_id ]
    end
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

  test "shares on the origin when given a linked creative" do
    origin = Collavre::Creative.create!(user: @owner, description: "Origin")
    link = Collavre::Creative.create!(user: @owner, origin_id: origin.id)
    saved, registration = register({ name: "Linked Sharer" }, creative_id: link.id)

    assert saved
    assert_equal origin.id, registration.shared_creative_id
    assert Collavre::CreativeShare.exists?(creative: origin, user: registration.agent)
    refute Collavre::CreativeShare.exists?(creative: link, user: registration.agent)
    assert origin.has_permission?(registration.agent, :feedback)
  end

  test "does not share on a missing creative or one the owner cannot administer" do
    foreign = Collavre::Creative.create!(user: users(:two), description: "Not mine")

    [ foreign.id, 0 ].each_with_index do |creative_id, index|
      saved, registration = register({ name: "Outsider #{index}" }, creative_id: creative_id)
      assert saved
      assert_nil registration.shared_creative_id
      assert_equal [ @owner.inbox_creative.id ], Collavre::CreativeShare.where(user: registration.agent).pluck(:creative_id)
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
