# frozen_string_literal: true

require "test_helper"
require "webmock/minitest"

module Collavre
  class HttpClientTest < ActiveSupport::TestCase
    ENDPOINT = "https://api.example.test/v1/resource"

    FakeStreamingResponse = Struct.new(:chunks, :content_length) do
      def code = "200"
      def message = "OK"
      def to_hash = {}
      def [](header) = header == "Content-Length" ? content_length : nil
      def read_body(&block) = chunks.each(&block)
    end

    FakeStreamingHttp = Struct.new(:response) do
      attr_accessor :use_ssl, :open_timeout, :read_timeout

      def request(_request)
        yield response
        response
      end
    end

    setup { WebMock.disable_net_connect! }
    teardown { WebMock.allow_net_connect! }

    test "get returns a parsed JSON response and success flag" do
      stub_request(:get, ENDPOINT)
        .with(headers: { "Authorization" => "Bearer tok" })
        .to_return(status: 200, body: { ok: true }.to_json, headers: { "Content-Type" => "application/json" })

      client = HttpClient.new(default_headers: { "Authorization" => "Bearer tok" })
      response = client.get(ENDPOINT)

      assert_predicate response, :success?
      assert_equal 200, response.code
      assert_equal({ "ok" => true }, response.json)
    end

    test "get appends the query string from the url" do
      stub_request(:get, "#{ENDPOINT}?page=2").to_return(status: 200, body: "{}")

      HttpClient.new.get("#{ENDPOINT}?page=2")

      assert_requested :get, "#{ENDPOINT}?page=2"
    end

    test "post sends the body and per-request headers" do
      stub_request(:post, ENDPOINT).to_return(status: 201, body: { id: 1 }.to_json)

      response = HttpClient.new.post(
        ENDPOINT,
        body: { name: "x" }.to_json,
        headers: { "Content-Type" => "application/json" }
      )

      assert_equal 201, response.code
      assert_requested :post, ENDPOINT,
        body: { name: "x" }.to_json,
        headers: { "Content-Type" => "application/json" }
    end

    test "non-success responses are returned, not raised" do
      stub_request(:get, ENDPOINT).to_return(status: 404, body: "nope")

      response = HttpClient.new.get(ENDPOINT)

      assert_not response.success?
      assert_equal 404, response.code
    end

    test "wraps a timeout in ConnectionError" do
      stub_request(:get, ENDPOINT).to_timeout

      assert_raises(HttpClient::ConnectionError) { HttpClient.new.get(ENDPOINT) }
    end

    test "wraps a socket error in ConnectionError" do
      stub_request(:get, ENDPOINT).to_raise(Errno::ECONNREFUSED)

      assert_raises(HttpClient::ConnectionError) { HttpClient.new.get(ENDPOINT) }
    end

    test "json returns nil for an empty body" do
      stub_request(:delete, ENDPOINT).to_return(status: 204, body: "")

      assert_nil HttpClient.new.delete(ENDPOINT).json
    end

    test "stops reading a response that exceeds the configured byte limit" do
      stub_request(:get, ENDPOINT).to_return(status: 200, body: "x" * 20)

      error = assert_raises(HttpClient::ResponseTooLarge) do
        HttpClient.new(max_response_bytes: 10).get(ENDPOINT)
      end

      assert_match(/10 bytes/, error.message)
    end

    test "enforces the byte limit while streaming without a content length" do
      response = FakeStreamingResponse.new([ "12345", "67890" ], nil)
      client = HttpClient.new(max_response_bytes: 8)

      error = assert_raises(HttpClient::ResponseTooLarge) do
        client.send(:bounded_response, FakeStreamingHttp.new(response), Net::HTTP::Get.new("/"))
      end

      assert_match(/8 bytes/, error.message)
    end

    test "returns a bounded response when the streamed body fits" do
      response = FakeStreamingResponse.new([ '{"ok":', "true}" ], "11")
      client = HttpClient.new(max_response_bytes: 16)

      result = client.send(:bounded_response, FakeStreamingHttp.new(response), Net::HTTP::Get.new("/"))

      assert_equal({ "ok" => true }, result.json)
    end

    test "enforces an overall deadline while a response keeps streaming" do
      response = FakeStreamingResponse.new([], nil)
      response.define_singleton_method(:read_body) do |&block|
        loop do
          sleep 0.01
          block.call("x")
        end
      end
      client = HttpClient.new(max_response_bytes: 1.megabyte, request_timeout: 0.05)
      http = FakeStreamingHttp.new(response)

      error = assert_raises(HttpClient::ConnectionError) do
        client.stub(:build_connection, http) { client.get(ENDPOINT) }
      end

      assert_match(/Timeout::Error/, error.message)
    end

    test "pins policy-protected requests to the validated address" do
      stub_request(:get, ENDPOINT).to_return(status: 200)
      with_pinned_client([ "8.8.8.8" ]) do |client, connections|
        assert_predicate client.get(ENDPOINT), :success?
        assert_equal "api.example.test", connections.first.address
        assert_equal [ "8.8.8.8" ], connections.map(&:ipaddr)
      end
    end

    ADDRESSES = %w[2001:4860:4860::8888 8.8.8.8].freeze

    test "tries validated addresses in order and sends the POST once" do
      stub_request(:post, ENDPOINT).to_return(status: 201)
      with_pinned_client(ADDRESSES, Errno::EHOSTUNREACH) do |client, connections|
        assert_equal 201, client.post(ENDPOINT, body: "hello").code
        assert_equal ADDRESSES, connections.map(&:ipaddr)
        assert_equal "api.example.test", connections.last.address
        assert_not connections.last.started?
        assert_requested :post, ENDPOINT, body: "hello", times: 1
      end
    end

    test "keeps the response limit after an open timeout" do
      stub_request(:get, ENDPOINT).to_return(body: "large")
      with_pinned_client(ADDRESSES, Net::OpenTimeout, max_response_bytes: 2) do |client, connections|
        assert_raises(HttpClient::ResponseTooLarge) { client.get(ENDPOINT) }
        assert_equal ADDRESSES, connections.map(&:ipaddr)
        assert_not connections.last.started?
      end
    end

    test "wraps the last connection failure" do
      with_pinned_client(ADDRESSES, SocketError, Errno::ECONNREFUSED) do |client, connections|
        error = assert_raises(HttpClient::ConnectionError) { client.get(ENDPOINT) }
        assert_instance_of Errno::ECONNREFUSED, error.cause
        assert_equal ADDRESSES, connections.map(&:ipaddr)
      end
    end

    test "does not retry TLS errors" do
      with_pinned_client(ADDRESSES, OpenSSL::SSL::SSLError) do |client, connections|
        error = assert_raises(HttpClient::ConnectionError) { client.get(ENDPOINT) }
        assert_instance_of OpenSSL::SSL::SSLError, error.cause
        assert_equal 1, connections.size
      end
    end

    test "never replays a request after a read timeout or reset" do
      stub_request(:post, ENDPOINT).to_raise(Net::ReadTimeout).then.to_raise(Errno::ECONNRESET)
      [ Net::ReadTimeout, Errno::ECONNRESET ].each do |failure|
        with_pinned_client(ADDRESSES) do |client, connections|
          error = assert_raises(HttpClient::ConnectionError) { client.post(ENDPOINT) }
          assert_instance_of failure, error.cause
          assert_equal 1, connections.size
          assert_not connections.first.started?
        end
      end
    end

    test "the overall deadline stops connection attempts" do
      with_pinned_client(ADDRESSES, -> { sleep 1 }, request_timeout: 0.05) do |client, connections|
        error = assert_raises(HttpClient::ConnectionError) { client.get(ENDPOINT) }
        assert_instance_of Timeout::Error, error.cause
        assert_equal 1, connections.size
      end
    end

    private

    def with_pinned_client(addresses, *failures, **options)
      policy = Minitest::Mock.new
      policy.expect(:resolve!, addresses, [ URI(ENDPOINT) ])
      client = HttpClient.new(endpoint_policy: policy, **options)
      connections = []
      constructor = Net::HTTP.method(:new)
      factory = lambda do |host, port, proxy|
        assert_nil proxy
        http = constructor.call(host, port, proxy)
        connections << http
        failure = failures.shift
        http.define_singleton_method(:start) { failure.is_a?(Proc) ? failure.call : raise(failure) } if failure
        http
      end
      Net::HTTP.stub(:new, factory) { yield client, connections }
      policy.verify
    end
  end
end
