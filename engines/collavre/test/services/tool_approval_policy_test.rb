# frozen_string_literal: true

require "test_helper"

class ToolApprovalPolicyTest < ActiveSupport::TestCase
  setup do
    @agent = users(:ai_bot)
  end

  test "new_task respects approvals on each operation it performs" do
    refute Collavre::ToolApprovalPolicy.required?("new_task")
    %w[creative_create_service topic_update topic_message_create new_task].each do |name|
      @agent.update!(agent_conf: { "approval" => { "tools" => [ name ] } }.to_yaml)
      assert Collavre::ToolApprovalPolicy.required?("new_task", agent: @agent)
    end
  end

  test "dynamic tools flagged for approval require it" do
    McpTool.create!(creative: Creative.create!(user: users(:one), description: "Tools"), name: "gated_tool",
                    source_code: "x", approved_at: Time.current, requires_approval: true)

    assert Collavre::ToolApprovalPolicy.required?("gated_tool")
  end

  test "system tools require it only when they declare it" do
    refute Collavre::ToolApprovalPolicy.required?("creative_batch_service")
    refute Collavre::ToolApprovalPolicy.required?("creative_retrieval_service")

    Collavre::Tools::CreativeBatchService.stub(:requires_approval?, true) do
      assert Collavre::ToolApprovalPolicy.required?("creative_batch_service")
    end
  end

  test "an agent's approval list applies to that agent only" do
    @agent.update!(agent_conf: { "approval" => { "tools" => [ "creative_update_service" ] } }.to_yaml)

    assert Collavre::ToolApprovalPolicy.required?("creative_update_service", agent: @agent)
    refute Collavre::ToolApprovalPolicy.required?("creative_update_service", agent: users(:one))
    refute Collavre::ToolApprovalPolicy.required?("creative_update_service")
    refute Collavre::ToolApprovalPolicy.agent_requires_approval?(nil, "creative_update_service")
  end

  test "only tools acting on the creative owner's account are owner-only, through any wrapper" do
    policy = Collavre::ToolApprovalPolicy
    wrapped = { "action" => "call", "tool_name" => "ai_agent_create", "arguments" => { "name" => "X" } }

    assert policy.creative_owner_only?("ai_agent_create")
    assert policy.creative_owner_only?("ai_agent_create", { "name" => "X" })
    assert policy.creative_owner_only?("meta_tool", wrapped)
    assert policy.creative_owner_only?("meta_tool", { action: "run", tool_name: "meta_tool", arguments: wrapped })
    refute policy.creative_owner_only?("meta_tool", wrapped.merge("action" => "get"))
    refute policy.creative_owner_only?("meta_tool", "ai_agent_create")
    refute policy.creative_owner_only?("creative_retrieval_service", { "id" => 1 })
    refute policy.creative_owner_only?("no_such_tool")
  end
end
