require "test_helper"
require_relative "../support/mcp_session_helper"

class McpServerTest < ActionDispatch::IntegrationTest
  include McpSessionHelper

  setup do
    @application = Doorkeeper::Application.create!(
      name: "Test Client",
      redirect_uri: "urn:ietf:wg:oauth:2.0:oob",
      scopes: "public",
      owner: users(:one)
    )
    @token = Doorkeeper::AccessToken.create!(
      application: @application,
      resource_owner_id: users(:one).id,
      scopes: "public"
    )
  end

  teardown { close_mcp_sessions }

  test "mcp sse endpoint requires authentication" do
    get "/mcp/sse"
    assert_response :unauthorized
    assert_equal 'Bearer realm="Doorkeeper"', response.headers["WWW-Authenticate"]
  end

  test "mcp sse endpoint is available with valid token" do
    get "/mcp/sse", headers: { "Authorization" => "Bearer #{@token.token}" }
    assert_response :success
    assert_equal "text/event-stream", response.content_type
    assert_equal "no-cache", response.headers["Cache-Control"]
  end

  test "mcp messages endpoint requires authentication" do
    post "/mcp/messages", params: { jsonrpc: "2.0", method: "ping", id: 1 }.to_json, headers: { "Content-Type" => "application/json" }
    assert_response :unauthorized
  end

  test "mcp messages endpoint accepts valid token" do
    post_mcp(mcp_session.endpoint, @token.token, method: "ping", id: 1)
    assert_response :success
  end

  test "an mcp tools/call is recorded once as an mcp tool usage" do
    call_mcp("cron_list")
    assert_response :success

    usage = Collavre::ToolUsage.sole
    assert_equal [ "mcp", "cron_list", true ], [ usage.source, usage.tool_name, usage.succeeded ]
    assert_equal [ users(:one).id ], usage.requester_ids
  end

  test "agent token rejects unselected direct and nested tools and accepts selected tools" do
    agent = users(:ai_bot)
    agent.update!(tools: %w[meta_tool cron_list])
    @token.update!(resource_owner_id: agent.id)
    assert_discovery_names(%w[cron_list meta_tool])
    assert_mcp_denied("cron_cancel", { key: "missing" })
    assert_mcp_denied("meta_tool", { action: "run", tool_name: "cron_cancel", arguments: { key: "missing" } })
    assert_mcp_denied("meta_tool", { action: "run", tool_name: "meta_tool", arguments: {
      action: "call", tool_name: "cron_cancel", arguments: { key: "missing" }
    } })
    call_mcp("cron_list")
    assert Collavre::ToolUsage.last.succeeded
    agent.update!(tools: [ "meta_tool" ])
    assert_discovery_names([ "meta_tool" ])
    agent.update!(tools: [])
    assert_discovery_names([])
    assert_mcp_denied("cron_list")
  end

  test "per-user workspace callback token enforces the agent selection instead of human token owner" do
    gateway = Collavre::AgentGateway.create!(owner: users(:one), name: "Permission test",
      base_url: "https://proxy.example.com", admin_key: "admin", completion_key: "completion",
      identity_secret: "p" * 32, workspace_mode: :per_user)
    agent = users(:ai_bot)
    agent.update!(created_by_id: users(:one).id, llm_vendor: "cli_proxy", agent_gateway: gateway, tools: %w[meta_tool cron_list])
    workspace = Collavre::AgentWorkspace.resolve!(agent: agent, user: users(:one))
    @token = Doorkeeper::AccessToken.find(workspace.callback_access_token_id)
    @bearer = workspace.callback_token
    assert_equal users(:one).id, @token.resource_owner_id
    assert_discovery_names(%w[cron_list meta_tool])
    assert_mcp_denied("cron_cancel", { key: "missing" })
    assert_mcp_denied("meta_tool", { action: "run", tool_name: "cron_cancel", arguments: { key: "missing" } })
    call_mcp("cron_list")
    assert Collavre::ToolUsage.last.succeeded
    agent.update!(tools: [ "meta_tool" ])
    assert_discovery_names([ "meta_tool" ])
    agent.update!(tools: [])
    assert_discovery_names([])
    assert_mcp_denied("cron_list")
  end

  test "human tokens retain discovery beyond agent selections" do
    names = discovered_names
    assert_includes names, "cron_cancel"
    assert_includes names, "creative_retrieval_service"
  end

  private

  def assert_discovery_names(expected)
    assert_equal expected.sort, discovered_names.sort
    return if expected.empty?

    payload = call_mcp("meta_tool", { action: "list" }).fetch("result").fetch("content").first.fetch("text")
    assert_equal expected.sort, payload.scan(/\bname: "([^"]+)"/).flatten.sort
  end

  def discovered_names
    mcp_request("tools/list").fetch("result").fetch("tools").map { |tool| tool["name"] }
  end

  def call_mcp(name, arguments = {})
    mcp_request("tools/call", { name: name, arguments: arguments })
  end

  def mcp_request(method, params = {})
    id = @request_id = @request_id.to_i + 1
    post_mcp(mcp_session.endpoint, bearer, method: method, id: id, params: params)
    assert_response :success
    mcp_session.responses_through(id).last
  end

  def mcp_session
    @mcp_session ||= open_mcp_session(bearer)
  end

  def bearer
    @bearer || @token.token
  end

  def assert_mcp_denied(name, arguments = {})
    result = Collavre::Tools::CronCancelService.stub(:new, -> { flunk "Denied tool must not execute" }) do
      call_mcp(name, arguments)
    end
    assert result["error"] || result.dig("result", "isError"), result.inspect
  end
end
