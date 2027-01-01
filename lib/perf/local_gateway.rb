# frozen_string_literal: true

module Perf
  # Local stand-in for the CLI proxy. Only the fake model receives the
  # request body. Never forward gateway headers or follow a supplied URL.
  class LocalGateway
    def initialize(base_url, llm, mode)
      @server = URI(base_url)
      raise ArgumentError unless Rails.env.desktop? && @server.host == "127.0.0.1"

      @direct = mode == "direct"
      @model = URI(llm.base_url)
      @workers = []
    end

    def start(fixtures)
      @gateway = create_gateway(fixtures)
      if @gateway.reverse?
        token = @gateway.issue_tunnel_registration_token!
        _, @credential = Collavre::AgentGateway.register_tunnel(token, name: "perf", version: "1")
      end
      @gateway.reload.update!(health_status: :ok, health_checked_at: Time.current)
      fixtures.agents.each do |agent|
        agent.update!(creator: @gateway.owner, agent_gateway: @gateway, llm_vendor: "cli_proxy", gateway_url: nil)
      end
      start_poller if @gateway.reverse?
    end

    def stop
      @stopping = true
      # The poller can still append workers until it exits.
      poll_error = @poller&.value
      errors = [ poll_error, *@workers.map(&:value) ].compact
      errors.each { |error| warn "Gateway relay: #{error.message}" }
      raise errors.first if errors.any? && !$!
    ensure
      @gateway.revoke_tunnel_credential! if @credential
      @gateway&.update!(active: false)
    end

    private

    def background
      Thread.new do
        yield
        nil
      rescue StandardError => error
        error
      end
    end

    def create_gateway(fixtures)
      Collavre::AgentGateway.create!(
        owner: fixtures.users.first, name: "perf-#{SecureRandom.hex(8)}", connection_mode: @direct ? :direct : :reverse,
        desktop_managed: @direct, base_url: (@model.to_s if @direct),
        admin_key: SecureRandom.hex, completion_key: SecureRandom.hex, identity_secret: SecureRandom.hex(32)
      )
    end

    def start_poller
      @poller = background do
        until @stopping
          poll.each { |job| @workers << background { relay(job) } }
          sleep 0.1
        end
      end
    end

    def request(req)
      req["Authorization"] = "Bearer #{@credential}"
      response = Net::HTTP.start(@server.host, @server.port) { |http| http.request(req) }
      yield response if block_given?
      response.value
      response
    end

    def poll
      response = request(Net::HTTP::Get.new("/gateway_tunnel/jobs?capacity=64&wait=0"))
      response.code == "204" ? [] : JSON.parse(response.body).fetch("jobs")
    end

    def relay(job)
      path = "/gateway_tunnel/jobs/#{job.fetch('id')}/events"
      seq = 0
      send_event = proc do |type, **fields|
        post = Net::HTTP::Post.new(path, "Content-Type" => "application/json")
        post.body = JSON.generate(events: [ fields.merge(type: type, seq: seq) ])
        request(post) { |response| return if response.code == "410" }
        seq += 1
      end
      unless job["path"] == "/v1/chat/completions"
        send_event.call("head", status: 200, headers: { "content-type" => "application/json" })
        send_event.call("chunk", data_base64: Base64.strict_encode64('{"status":"ok","engines":{"ready":1,"total":1}}'))
        return send_event.call("end")
      end

      post = Net::HTTP::Post.new("/v1/chat/completions", "Content-Type" => "application/json")
      post.body = Base64.strict_decode64(job.fetch("body_base64"))
      Net::HTTP.start(@model.host, @model.port) do |http|
        http.request(post) do |response|
          send_event.call("head", status: response.code.to_i, headers: { "content-type" => response.content_type })
          response.read_body { |data| send_event.call("chunk", data_base64: Base64.strict_encode64(data)) unless data.empty? }
        end
      end
      send_event.call("end")
    end
  end
end
