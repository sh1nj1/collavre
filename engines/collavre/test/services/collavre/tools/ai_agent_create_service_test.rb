# frozen_string_literal: true

require "test_helper"

class Collavre::Tools::AiAgentCreateServiceTest < ActiveSupport::TestCase
  setup do
    @alice, @bob = users(:one), users(:two)
    @inbox = Collavre::Creative.inbox_for(@alice)
    @kollavy = Collavre::Kollavy.seed!
    @task = Collavre::Task.create!(agent: @kollavy, creative: @inbox, name: "Alice asks")
    Collavre::Current.user = @kollavy
    Collavre::Current.agent_turn = { task: @task, user: @alice }
    @tool = Collavre::Tools::AiAgentCreateService.new
  end

  teardown { Collavre::Current.reset }

  test "is granted to Kollavy by default and always waits for approval" do
    tool = Collavre::Tools::AiAgentCreateService

    assert tool.user_permitted?(@kollavy)
    refute tool.user_permitted?(@alice)
    assert tool.requires_approval?
    assert Collavre::ToolApprovalPolicy.required?("ai_agent_create", agent: @alice)
    assert_includes Collavre::Kollavy::TOOLS, "ai_agent_create"
    assert_includes @kollavy.tools, "ai_agent_create"
    assert_includes @kollavy.system_prompt, "call `ai_agent_create` immediately in this turn"
    assert_includes @kollavy.system_prompt, "Only report success after the tool returns"
  end

  test "registers an agent owned by the conversation's owner and shares it there" do
    result = @tool.call(name: "Code Reviewer", instructions: "Review pull requests.")

    agent = Collavre::User.find(result[:id])
    assert result[:success]
    assert_equal @alice.id, agent.created_by_id
    assert_equal @alice.id, result[:owner_id]
    assert_equal "Code Reviewer", result[:name]
    assert_equal "code_reviewer@ai.local", result[:email]
    assert_equal "Review pull requests.", agent.system_prompt
    assert_equal Collavre::AgentRegistration::AUTO_TRIGGER, agent.routing_expression
    assert_equal [ agent.llm_vendor, agent.llm_model ], [ result[:llm_vendor], result[:llm_model] ]
    assert_empty agent.tools
    assert_equal @inbox.id, result[:shared_creative_id]
    assert Collavre::CreativeShare.exists?(creative: @inbox, user: agent, permission: :feedback)
    assert Collavre::Contact.exists?(user: @alice, contact_user: agent)
    assert_equal "/users/#{agent.id}/edit_ai", result[:edit_path]
  end

  test "an explicitly granted agent can register for the creative owner until revoked" do
    agent = users(:ai_bot)
    task = Collavre::Task.create!(agent: agent, creative: @inbox, name: "Bob asks")
    Collavre::Current.user = agent
    Collavre::Current.agent_turn = { task: task, user: @bob }
    unavailable = I18n.t("collavre.mcp_tools.unavailable")
    agent.update!(tools: [])
    assert_equal unavailable, @tool.call(name: "Denied")[:error]

    agent.update!(tools: %w[ai_agent_create])
    assert Collavre::McpToolAccess.allowed?("ai_agent_create")
    assert Collavre::ToolApprovalPolicy.required?("ai_agent_create", agent: agent)
    result = @tool.call(name: "Reviewer")
    created = Collavre::User.find(result.fetch(:id))
    assert_equal @alice.id, created.created_by_id
    assert_empty created.tools

    Collavre::User.find(agent.id).update!(tools: [])
    assert_no_difference "Collavre::User.count" do
      refute Collavre::McpToolAccess.allowed?("ai_agent_create")
      assert_equal unavailable, @tool.call(name: "Revoked")[:error]
    end
  end

  test "mention trigger answers only when mentioned" do
    result = @tool.call(name: "Quiet", trigger: "mention")

    assert_equal Collavre::AgentRegistration::MENTION_TRIGGER, Collavre::User.find(result[:id]).routing_expression
  end

  test "rejects an unknown trigger and a blank name" do
    assert_no_difference "Collavre::User.count" do
      assert_equal I18n.t("collavre.kollavy.agent_trigger_invalid"), @tool.call(name: "X", trigger: "always")[:error]
      assert_equal I18n.t("collavre.kollavy.agent_name_required"), @tool.call(name: "  ")[:error]
    end
  end

  test "reports validation errors from registration" do
    Collavre::User.create!(email: "taken@ai.local", name: "Taken", password: "password-123")
    Collavre::AgentRegistration.stub(:generate_id, "taken") do
      assert_no_difference "Collavre::User.count" do
        assert_match(/Email/i, @tool.call(name: "Taken")[:error])
      end
    end
  end

  test "refuses human and anonymous callers" do
    [ @alice, nil ].each do |user|
      Collavre::Current.user = user
      assert_no_difference "Collavre::User.count" do
        assert_equal I18n.t("collavre.mcp_tools.unavailable"), @tool.call(name: "Mine")[:error]
      end
    end
  end

  test "fails closed without a turn that belongs to the caller" do
    owner_required = I18n.t("collavre.kollavy.agent_owner_required")
    other_agent = Collavre::User.create!(email: "other@ai.local", name: "Other", password: "password-123", llm_vendor: "google")
    turns = [
      nil,
      { user: @alice },
      { task: Collavre::Task.create!(agent: other_agent, creative: @inbox, name: "Not Kollavy's"), user: @alice },
      { task: Collavre::Task.create!(agent: @kollavy, name: "No creative"), user: @alice }
    ]

    turns.each do |turn|
      Collavre::Current.agent_turn = turn
      assert_no_difference "Collavre::User.count" do
        assert_equal owner_required, @tool.call(name: "Orphan")[:error]
      end
    end
  end

  test "refuses a conversation whose creative belongs to an agent" do
    owner_required = I18n.t("collavre.kollavy.agent_owner_required")
    bot = Collavre::User.create!(email: "owner-bot@ai.local", name: "Owner Bot", password: "password-123", llm_vendor: "google")
    bot_creative = Collavre::Creative.create!(user: bot, description: "Bot space")
    Collavre::Current.agent_turn = { task: Collavre::Task.create!(agent: @kollavy, creative: bot_creative, name: "Bot"), user: @alice }
    assert_equal owner_required, @tool.call(name: "Nested")[:error]
  end

  test "the owner is the creative's owner, not whoever asked" do
    Collavre::Current.agent_turn = { task: @task, user: @bob }

    result = @tool.call(name: "Asked By Bob")

    assert_equal @alice.id, Collavre::User.find(result[:id]).created_by_id
  end
end
