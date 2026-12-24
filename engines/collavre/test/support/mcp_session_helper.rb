# frozen_string_literal: true

require "socket"

# Opens real MCP SSE sessions through the full Rack stack, using a socket pair
# in place of the connection the web server would hand over.
module McpSessionHelper
  class Session
    attr_reader :endpoint, :bearer

    def initialize(bearer, query: nil)
      @bearer = bearer
      @buffer = "".b
      @lock = Mutex.new
      @client, server = UNIXSocket.pair
      # A response can exceed the socket buffer, so keep reading as a client does.
      @reader = Thread.new { read_stream }
      env = Rack::MockRequest.env_for([ "/mcp/sse", query ].compact.join("?"),
        "HTTP_HOST" => "www.example.com", "HTTP_AUTHORIZATION" => "Bearer #{bearer}")
      env["rack.hijack"] = -> { env["rack.hijack_io"] = server }
      _status, _headers, body = Rails.application.call(env)
      # As a web server does; Rails ends the request (query cache, Current) here.
      body.close if body.respond_to?(:close)
      @endpoint = read_until(/^event: endpoint\ndata: (.+)\n\n/)[1]
    end

    # Reads JSON-RPC responses until the given id arrives, returning all of them.
    def responses_through(id)
      read_until(/^data: \{.*"id":#{Regexp.escape(id.to_json)}[,}].*\n\n/)
      responses
    end

    # Every response received so far. Server pings carry a method, not a result.
    def responses
      received.scan(/^data: (\{.*\})\n\n/).map { |(json)| JSON.parse(json) }.reject { |message| message.key?("method") }
    end

    def close
      @reader.kill.join
      @client.close unless @client.closed?
    end

    private

    def read_until(pattern)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
      loop do
        match = received.match(pattern)
        return match if match
        raise "No MCP message matching #{pattern.inspect}" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

        sleep 0.01
      end
    end

    def received
      @lock.synchronize { @buffer.dup }.force_encoding(Encoding::UTF_8).scrub
    end

    def read_stream
      loop do
        chunk = @client.readpartial(65_536)
        @lock.synchronize { @buffer << chunk.b }
      end
    rescue IOError, SystemCallError
      # The server closed the stream.
    end
  end

  def open_mcp_session(bearer, **options)
    Session.new(bearer, **options).tap { |session| (@mcp_sessions ||= []) << session }
  end

  def close_mcp_sessions
    @mcp_sessions&.each(&:close)
  end

  def post_mcp(endpoint, bearer, method:, id:, params: {})
    post endpoint,
      params: { jsonrpc: "2.0", method: method, id: id, params: params }.to_json,
      headers: { "Authorization" => "Bearer #{bearer}", "Content-Type" => "application/json" }
  end
end
