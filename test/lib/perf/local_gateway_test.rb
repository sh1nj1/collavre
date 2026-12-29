# frozen_string_literal: true

require "test_helper"
require Rails.root.join("lib/perf/multi_user_agent_load").to_s

module Perf
  class LocalGatewayTest < ActiveSupport::TestCase
    BASE = "http://127.0.0.1:4999"

    setup do
      @llm = FakeLlmServer.new(stream_seconds: 0.01).start
      @fixtures = MultiUserAgentLoad::Fixtures.new(user_count: 1, agent_count: 1, gateway_url: @llm.base_url).prepare!
    end

    teardown { @llm.stop }

    test "only runs against desktop loopback" do
      assert_raises(ArgumentError) { LocalGateway.new(BASE, @llm, "direct") }
      Rails.env.stub(:desktop?, true) do
        assert_raises(ArgumentError) { LocalGateway.new("https://example.org", @llm, "reverse") }
      end
    end

    test "direct gateway sends the agent to the fake model and retires on shutdown" do
      proxy = local_gateway("direct")
      proxy.start(@fixtures)
      gateway = @fixtures.agents.first.reload.agent_gateway
      assert_equal @llm.base_url, gateway.completion_base_url
      assert gateway.health_reachable?
      proxy.stop
      assert_not gateway.reload.active?
    end

    test "reverse gateway polls and uploads ordered model and health events then revokes its credential" do
      proxy = local_gateway("reverse")
      uploads = Queue.new
      jobs = [
        { id: "health", path: "/health/ready" },
        { id: "stream", path: "/v1/chat/completions", body_base64: Base64.strict_encode64('{"stream":true}') }
      ]
      request = lambda do |req|
        if req.is_a?(Net::HTTP::Get)
          batch = jobs.shift(2)
          Struct.new(:code, :body).new(batch.empty? ? "204" : "200", JSON.generate(jobs: batch))
        else
          uploads << [ req.path, JSON.parse(req.body).fetch("events").first ]
        end
      end
      proxy.stub(:request, request) do
        proxy.start(@fixtures)
        events = Hash.new { |hash, key| hash[key] = [] }
        Timeout.timeout(5) do
          until events.values.count { |list| list.last["type"] == "end" } == 2
            path, event = uploads.pop
            events[path] << event
          end
        end
        stream = events.fetch("/gateway_tunnel/jobs/stream/events")
        assert_equal "head", stream.first["type"]
        assert_equal (0...stream.size).to_a, stream.pluck("seq")
        assert_includes stream.filter_map { |e| Base64.decode64(e["data_base64"]) if e["data_base64"] }.join, "[DONE]"
      ensure
        proxy.stop
      end
      assert_not @fixtures.agents.first.reload.agent_gateway.tunnel_registered?
    end

    test "410 ends only the cancelled event upload and is still an error when polling" do
      proxy = local_gateway("reverse")
      uploads = Queue.new
      client = Object.new
      client.define_singleton_method(:request) do |req|
        uploads << [ req.path, JSON.parse(req.body)["events"].first["type"] ] if req.body
        if req.path.include?("/live/")
          Net::HTTPOK.new("1.1", "200", "OK")
        else
          Net::HTTPGone.new("1.1", "410", "Gone")
        end
      end
      Net::HTTP.stub(:start, ->(*_args, &block) { block.call(client) }) do
        assert_raises(Net::HTTPClientException) { proxy.send(:poll) }
        workers = %w[cancelled live].map do |id|
          proxy.send(:background) { proxy.send(:relay, { "id" => id, "path" => "/health" }) }
        end
        proxy.instance_variable_set(:@workers, workers)
        proxy.stop
      end
      events = Array.new(uploads.size) { uploads.pop }.group_by(&:first)
      assert_equal %w[head], events.fetch("/gateway_tunnel/jobs/cancelled/events").map(&:last)
      assert_equal %w[head chunk end], events.fetch("/gateway_tunnel/jobs/live/events").map(&:last)
    end

    test "shutdown waits for every relay and preserves an existing load error" do
      proxy = local_gateway("reverse")
      finished = false
      proxy.instance_variable_set(:@poller, proxy.send(:background) { raise "poll failed" })
      proxy.instance_variable_set(:@workers, [
        proxy.send(:background) { raise "upload failed" },
        proxy.send(:background) { sleep 0.02; finished = true }
      ])
      _, warnings = capture_io do
        error = assert_raises(RuntimeError) { proxy.stop }
        assert_equal "poll failed", error.message
        assert finished
        original = assert_raises(ArgumentError) do
          begin
            raise ArgumentError, "load failed"
          ensure
            proxy.stop
          end
        end
        assert_equal "load failed", original.message
      end
      assert_includes warnings, "upload failed"
    end

    test "checks the entire saved reply, including the last chunk and recipient" do
      load = MultiUserAgentLoad.new(base_url: BASE, users: 1, agents: 1)
      tag = "#{load.instance_variable_get(:@run_id)}-u1-a1"
      text = Array.new(FakeLlmServer::DEFAULT_CHUNKS) { |i| FakeLlmServer.piece(tag, i) }.join
      comment = Collavre::Comment.create!(creative: @fixtures.workspaces.first, topic: @fixtures.topics.first.first,
                                          user: @fixtures.agents.first, content: text)
      assert_equal 0, load.send(:reply_mismatches, @fixtures)
      comment.update_columns(content: text.chop)
      assert_operator load.send(:reply_mismatches, @fixtures), :>, 0
      comment.update_columns(content: text, topic_id: nil)
      assert_operator load.send(:reply_mismatches, @fixtures), :>, 0
    end

    test "poll authenticates with the tunnel credential and handles an empty queue" do
      proxy = local_gateway("reverse")
      proxy.instance_variable_set(:@credential, "local-token")
      response = Net::HTTPNoContent.new("1.1", "204", "No Content")
      client = Object.new
      headers = []
      client.define_singleton_method(:request) do |request|
        headers << request["Authorization"]
        response
      end
      Net::HTTP.stub(:start, ->(*_args, &block) { block.call(client) }) do
        assert_empty proxy.send(:poll)
      end
      assert_equal [ "Bearer local-token" ], headers
    end

    test "missing replies fail the report and retire the temporary gateway" do
      load = MultiUserAgentLoad.new(base_url: BASE, users: 1, agents: 1, log: StringIO.new)
      load.stub(:gateway_mode, "direct") do
        session = Object.new
        session.define_singleton_method(:login!) { |_email, _password| true }
        MultiUserAgentLoad::HttpSession.stub(:new, session) do
          load.stub(:drive, [ [], [], {} ]) do
            Rails.env.stub(:desktop?, true) do
              report = load.run
              assert_equal 1, report.to_h.dig(:meta, :reply_mismatches)
              assert_not report.passed?
              assert_not @fixtures.agents.first.reload.agent_gateway.active?
            end
          end
        end
      end
    end

    private

    def local_gateway(mode)
      Rails.env.stub(:desktop?, true) { LocalGateway.new(BASE, @llm, mode) }
    end
  end
end
