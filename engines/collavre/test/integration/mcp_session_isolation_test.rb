# frozen_string_literal: true

require "test_helper"
require_relative "../support/mcp_session_helper"

class McpSessionIsolationTest < ActionDispatch::IntegrationTest
  include McpSessionHelper

  setup do
    @application = Doorkeeper::Application.create!(
      name: "Test Client", redirect_uri: "urn:ietf:wg:oauth:2.0:oob", scopes: "public", owner: users(:one)
    )
    @alice = token_for(users(:one))
    @bob = token_for(users(:two))
  end

  teardown { close_mcp_sessions }

  test "a response is written to the session that sent the request" do
    alice = open_mcp_session(@alice)
    bob = open_mcp_session(@bob)

    post_mcp(alice.endpoint, @alice, method: "tools/list", id: 101)
    assert_response :success
    assert_equal [ 101 ], alice.responses_through(101).pluck("id")

    # Written after the first response, so reading through it covers both.
    post_mcp(bob.endpoint, @bob, method: "ping", id: 202)
    assert_equal [ 202 ], bob.responses_through(202).pluck("id")
    assert_equal [ 101 ], alice.responses.pluck("id")
  end

  test "two sessions of one user reusing a request id keep their own responses" do
    first = open_mcp_session(@alice)
    second = open_mcp_session(@alice)

    post_mcp(first.endpoint, @alice, method: "tools/list", id: 1)
    post_mcp(second.endpoint, @alice, method: "ping", id: 1)

    assert first.responses_through(1).sole.dig("result", "tools")
    assert_equal({}, second.responses_through(1).sole["result"])
  end

  test "a session answers its owner only and is otherwise not found" do
    alice = open_mcp_session(@alice)

    post_mcp(alice.endpoint, @bob, method: "ping", id: 1)
    assert_response :not_found
    foreign = response.body

    post_mcp("/mcp/messages?session_id=unknown", @bob, method: "ping", id: 1)
    assert_response :not_found
    assert_equal foreign, response.body
    assert_empty alice.responses
  end

  test "a request without a session is refused before the tool runs" do
    Collavre::Tools::CronListService.stub(:new, -> { flunk "Tool must not execute" }) do
      post_mcp("/mcp/messages", @alice, method: "tools/call", id: 1, params: { name: "cron_list", arguments: {} })
    end
    assert_response :bad_request
  end

  test "a refreshed token of the same user keeps using the open session" do
    session = open_mcp_session(@alice)

    post_mcp(session.endpoint, token_for(users(:one)), method: "ping", id: 7)

    assert_response :success
    assert_equal [ 7 ], session.responses_through(7).pluck("id")
  end

  test "an agent workspace has sessions separate from its owner" do
    session = open_mcp_session(@alice)
    workspace = create_workspace

    post_mcp(session.endpoint, workspace.callback_token, method: "ping", id: 1)

    assert_response :not_found
    assert_empty session.responses
  end

  test "the server chooses session ids and keeps other query parameters" do
    alice = open_mcp_session(@alice)
    session_id = Rack::Utils.parse_query(URI(alice.endpoint).query).fetch("session_id")

    bob = open_mcp_session(@bob, query: "client_id=#{session_id}&session_id=#{session_id}&keep=1")

    query = Rack::Utils.parse_query(URI(bob.endpoint).query)
    assert_equal "1", query["keep"]
    assert_not_equal session_id, query["session_id"]
    post_mcp(alice.endpoint, @alice, method: "ping", id: 5)
    assert_equal [ 5 ], alice.responses_through(5).pluck("id")
  end

  test "a closed session is forgotten" do
    session = open_mcp_session(@alice)
    session.close

    post_mcp(session.endpoint, @alice, method: "ping", id: 1)
    post_mcp(session.endpoint, @alice, method: "ping", id: 2)

    assert_response :not_found
  end

  private

  def token_for(user)
    Doorkeeper::AccessToken.create!(application: @application, resource_owner_id: user.id, scopes: "public").token
  end

  def create_workspace
    gateway = Collavre::AgentGateway.create!(owner: users(:one), name: "Isolation test",
      base_url: "https://proxy.example.com", admin_key: "admin", completion_key: "completion",
      identity_secret: "s" * 32, workspace_mode: :per_user)
    agent = users(:ai_bot)
    agent.update!(created_by_id: users(:one).id, llm_vendor: "cli_proxy", agent_gateway: gateway)
    Collavre::AgentWorkspace.resolve!(agent: agent, user: users(:one))
  end
end
