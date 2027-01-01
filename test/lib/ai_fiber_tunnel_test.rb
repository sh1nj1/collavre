# frozen_string_literal: true

require "test_helper"
require "async"
require_relative "../../engines/collavre/test/support/gateway_tunnel_test_helper"

class AiFiberTunnelTest < ActiveSupport::TestCase
  include GatewayTunnelTestHelper
  self.use_transactional_tests = false
  Current = Collavre::Current

  test "an idle reverse turn times out while another streams through the same single connection" do
    @gateway = create_reverse_gateway(connected: false)
    @gateway.update_columns(tunnel_credential_digest: SecureRandom.hex)
    @now = Time.current
    handler = ActiveRecord::Base.connection_handler
    config = ActiveRecord::Base.connection_db_config.configuration_hash.merge(pool: 1, checkout_timeout: 0.5)
    @pool = handler.establish_connection(config, role: :tunnel_test)
    Async do
      idle = turn("idle")
      live = turn("live")
      lease = idle.resume
      assert_kind_of ActiveRecord::ConnectionAdapters::AbstractAdapter, lease
      assert_equal 0, @pool.stat[:busy]
      assert_same lease, live.resume
      assert_equal 0, @pool.stat[:busy]

      silent, streaming = Collavre::GatewayTunnelJob.claim(@gateway, 2, now: @now)
      @now += 1.second
      upload(streaming, [ { seq: 0, type: "head", status: 200, headers: {} }, chunk(1, "first") ])
      assert_same lease, live.resume
      assert_equal 0, @pool.stat[:busy]
      @now += 1.second
      assert_equal "tunnel_timeout", idle.resume
      assert_predicate silent.reload, :cancelled?
      assert_predicate streaming.reload, :running?
      upload(streaming, [ chunk(2, "second"), { seq: 3, type: "end" } ])
      assert_equal [ [ "live", "live", "first" ], [ "live", "live", "second" ] ], live.resume
      assert_predicate streaming.reload, :completed?
    end.wait
  ensure
    handler&.remove_connection_pool(ActiveRecord::Base.connection_specification_name, role: :tunnel_test)
    @gateway&.destroy!
  end

  private

  def turn(tag)
    Fiber.new do
      ActiveRecord::Base.connected_to(role: :tunnel_test) do
        manager = Collavre::AiAgent::AgentLifecycleManager.new(task: Collavre::Task.new, agent: nil, creative: nil)
        Current.set(user: tag, mcp_task_id: tag, agent_lifecycle: manager) { exchange(tag) }
      ensure
        @pool.release_connection
      end
    rescue Collavre::GatewayTunnel::Error => error
      error.code
    end
  end

  def exchange(tag)
    chunks = []
    lease = @pool.lease_connection
    request = Collavre::GatewayTunnel::Exchange.new(
      gateway: @gateway, method: :post, path: "/v1/chat/completions", headers: {}, body: tag,
      idle_timeout: 2, clock: -> { @now }
    )
    # Yield at the actual sleep boundary, after ProviderWait runs.
    request.stub(:sleep, ->(_) { Fiber.yield(lease) }) do
      request.perform(on_head: ->(_) { }, on_chunk: lambda { |data|
        @pool.lease_connection
        chunks << [ Current.user, Current.mcp_task_id, data ]
      })
    end
    chunks
  end

  def chunk(seq, data)
    { seq: seq, type: "chunk", data_base64: Base64.strict_encode64(data) }
  end

  def upload(job, events)
    Collavre::GatewayTunnel::EventBatch.new(job.reload, events.map(&:stringify_keys), now: @now).apply
  end
end
