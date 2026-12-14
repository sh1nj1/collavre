# frozen_string_literal: true

require "net/http"
require "timeout"
require "uri"
require "json"

module Collavre
  # Thin, dependency-free HTTP wrapper over Net::HTTP shared across engines.
  #
  # It centralizes timeout configuration, TLS negotiation and transport-error
  # handling so vendor engines no longer each hand-roll their own Net::HTTP /
  # Faraday setup. Callers keep full ownership of their own response
  # parsing and domain error mapping — this wrapper only performs the request and
  # returns a small Response value object.
  #
  # Transport-layer failures (DNS, connection refused/reset, TLS handshake,
  # open/read timeouts) are wrapped in Collavre::HttpClient::ConnectionError so a
  # caller can rescue a single, stable error type regardless of the underlying
  # exception class.
  class HttpClient
    class Error < StandardError; end
    class ConnectionError < Error; end
    class ResponseTooLarge < Error; end

    DEFAULT_OPEN_TIMEOUT = 10
    DEFAULT_READ_TIMEOUT = 30

    # Transport-level exceptions that occur before any HTTP response exists.
    TRANSPORT_ERRORS = [
      SocketError, SystemCallError, Timeout::Error, IOError,
      OpenSSL::SSL::SSLError, Net::OpenTimeout, Net::ReadTimeout
    ].freeze

    REQUEST_CLASSES = {
      get: Net::HTTP::Get,
      post: Net::HTTP::Post,
      patch: Net::HTTP::Patch,
      put: Net::HTTP::Put,
      delete: Net::HTTP::Delete
    }.freeze

    # A minimal, read-only view over a Net::HTTP response.
    class Response
      attr_reader :code, :message, :body, :headers

      def initialize(net_response, body: net_response.body)
        @net_response = net_response
        @code = net_response.code.to_i
        @message = net_response.message
        @body = body
        @headers = net_response.to_hash
      end

      def success?
        @net_response.is_a?(Net::HTTPSuccess)
      end

      # Parse the response body as JSON, or nil when the body is empty.
      def json
        return nil if body.nil? || body.empty?

        JSON.parse(body)
      end
    end

    def initialize(open_timeout: DEFAULT_OPEN_TIMEOUT, read_timeout: DEFAULT_READ_TIMEOUT, default_headers: {},
                   endpoint_policy: nil, max_response_bytes: nil, request_timeout: nil)
      @open_timeout = open_timeout
      @read_timeout = read_timeout
      @default_headers = default_headers
      @endpoint_policy = endpoint_policy
      @max_response_bytes = max_response_bytes
      @request_timeout = request_timeout
    end

    def get(url, headers: {})
      request(:get, url, headers: headers)
    end

    def post(url, body: nil, headers: {})
      request(:post, url, body: body, headers: headers)
    end

    def patch(url, body: nil, headers: {})
      request(:patch, url, body: body, headers: headers)
    end

    def put(url, body: nil, headers: {})
      request(:put, url, body: body, headers: headers)
    end

    def delete(url, headers: {})
      request(:delete, url, headers: headers)
    end

    private

    def request(method, url, body: nil, headers: {})
      with_request_timeout { perform_request(method, url, body: body, headers: headers) }
    rescue *TRANSPORT_ERRORS => e
      raise ConnectionError, "#{e.class}: #{e.message}"
    end

    def perform_request(method, url, body:, headers:)
      uri = URI.parse(url)
      req = build_request(method, uri, body, headers)
      http = @endpoint_policy ? open_pinned_connection(uri) : build_connection(uri)
      return Response.new(http.request(req)) unless @max_response_bytes

      bounded_response(http, req)
    ensure
      http.finish if @endpoint_policy && http&.started?
    end

    def with_request_timeout(&block)
      return yield unless @request_timeout

      Timeout.timeout(@request_timeout, &block)
    end

    # Only opening the connection is safe to retry. A request may already
    # have reached the server even when reading its response fails.
    def open_pinned_connection(uri)
      addresses = @endpoint_policy.resolve!(uri)
      addresses.each_with_index do |address, index|
        http = build_connection(uri, address)
        begin
          return http.start
        rescue SystemCallError, Net::OpenTimeout, SocketError
          raise if index == addresses.size - 1
        end
      end
    end

    def build_connection(uri, address = nil)
      http = address ? Net::HTTP.new(uri.host, uri.port, nil) : Net::HTTP.new(uri.host, uri.port)
      http.ipaddr = address if address
      http.max_retries = 0 if address
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = @open_timeout
      http.read_timeout = @read_timeout
      http
    end

    def bounded_response(http, request)
      body = +""
      response = http.request(request) do |net_response|
        reject_declared_oversize!(net_response)
        net_response.read_body do |chunk|
          raise ResponseTooLarge, "HTTP response exceeds #{@max_response_bytes} bytes" if body.bytesize + chunk.bytesize > @max_response_bytes

          body << chunk
        end
      end
      Response.new(response, body: body)
    end

    def reject_declared_oversize!(response)
      content_length = response["Content-Length"].to_i
      return if content_length <= @max_response_bytes

      raise ResponseTooLarge, "HTTP response exceeds #{@max_response_bytes} bytes"
    end

    def build_request(method, uri, body, headers)
      path = uri.path.presence || "/"
      path = "#{path}?#{uri.query}" if uri.query.present?

      request_class = REQUEST_CLASSES.fetch(method) do
        raise ArgumentError, "Unsupported HTTP method: #{method}"
      end
      req = request_class.new(path)
      @default_headers.merge(headers).each { |key, value| req[key] = value }
      req.body = body unless body.nil?
      req
    end
  end
end
