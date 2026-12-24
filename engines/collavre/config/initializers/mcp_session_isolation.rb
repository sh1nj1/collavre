# frozen_string_literal: true

require "fast_mcp"

module Collavre
  # Adds the per-connection sessions of the MCP HTTP+SSE transport to FastMcp:
  # each stream announces an endpoint URL with its own session id, and a message
  # is answered on the session it names, for the owner who opened it.
  module McpSessionIsolation
    SESSION_PARAM = "session_id"

    # Stands in for the transport on the per-request server copy that
    # McpDiscoveryAccess builds, so every response of that request has one target.
    SessionChannel = Struct.new(:transport, :session_id) do
      def send_message(message)
        transport.send_to_session(session_id, message)
      end
    end

    def register_sse_client(client_id, stream, mutex = nil)
      super
      @sse_clients[client_id][:owner] = mcp_session_owner
    end

    # Every message belongs to a session; see SessionChannel.
    def send_message(_message)
      @logger.error("Dropped an MCP message that names no session")
      nil
    end

    def send_to_session(session_id, message)
      client = @sse_clients[session_id]
      return unless client

      client[:mutex].synchronize do
        client[:stream].write("data: #{JSON.generate(message)}\n\n")
        client[:stream].flush
      end
      nil
    rescue IOError, SystemCallError => e
      @logger.info("MCP session disconnected: #{e.message}")
      unregister_sse_client(session_id)
      nil
    end

    private

    # The server alone chooses session ids.
    def extract_client_id(_env)
      SecureRandom.urlsafe_base64(32)
    end

    # FastMcp appends the query string to the endpoint URL it announces.
    def setup_sse_connection(client_id, io, env)
      query = Rack::Utils.parse_query(env["QUERY_STRING"]).merge(SESSION_PARAM => client_id)
      super(client_id, io, env.merge("QUERY_STRING" => Rack::Utils.build_query(query)))
    end

    def handle_message_request_with_server(request, server)
      return super unless request.post?

      session_id = request.GET[SESSION_PARAM]
      return json_rpc_error_response(400, -32_600, "Missing session_id: post to the endpoint URL sent by the SSE stream") if session_id.blank?
      return json_rpc_error_response(404, -32_600, "Session not found") unless owned_session?(session_id)

      server.transport = SessionChannel.new(self, session_id)
      super
    end

    def owned_session?(session_id)
      client = @sse_clients[session_id]
      client.present? && client[:owner] == mcp_session_owner
    end

    # Not the token: clients refresh it while the stream stays open. An agent
    # workspace signs in as its human owner but must stay apart from them.
    def mcp_session_owner
      [ Collavre::Current.user&.id, Collavre::Current.mcp_agent_workspace&.id ]
    end
  end
end

FastMcp::Transports::RackTransport.prepend(Collavre::McpSessionIsolation)
