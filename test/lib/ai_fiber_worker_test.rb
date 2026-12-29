# frozen_string_literal: true

require "test_helper"
require "async"
require Rails.root.join("lib/perf/fake_llm_server").to_s

class AiFiberWorkerTest < ActiveSupport::TestCase
  Current = Collavre::Current
  Wait = Collavre::AiClient::ProviderWait

  test "only the AI queue uses fibers and zero restores threads" do
    original = ENV["AI_AGENT_FIBERS"]
    assert_equal :fiber, ActiveSupport::IsolatedExecutionState.isolation_level
    ENV.delete("AI_AGENT_FIBERS")
    assert_equal 40, ai_worker["fibers"]
    ENV["AI_AGENT_FIBERS"] = "40"
    assert_equal [ 40 ], workers.filter_map { |worker| worker["fibers"] }
    assert_nil ai_worker["threads"]
    assert_equal 40, ai_worker["fibers"]
    ENV["AI_AGENT_FIBERS"] = "0"
    assert_nil ai_worker["fibers"]
    assert_equal ENV.fetch("AI_AGENT_THREADS", 12).to_i, ai_worker["threads"]
    Collavre::SystemSetting.create!(key: "ai_worker_mode", value: "fiber")
    assert_equal 40, ai_worker["fibers"]
    Collavre::SystemSetting.create!(key: "ai_worker_fibers", value: "28")
    assert_equal 28, ai_worker["fibers"]
    assert_nil ai_worker["threads"]
  ensure
    ENV["AI_AGENT_FIBERS"] = original
  end

  test "one Solid Queue thread starts clean after a cancelled turn" do
    idle = Queue.new
    pool = SolidQueue::ThreadPool.new(1, on_idle: -> { idle << true })
    observations = Queue.new
    execution = Struct.new(:perform_block) do
      def perform
        perform_block.call
      end
    end
    pool.post(execution.new(lambda do
      Current.user = "cancelled"
      Current.mcp_task_id = 123
      Current.agent_turn = "first"
      raise Collavre::CancelledError
    rescue Collavre::CancelledError
      observations << Thread.current
    end))
    assert idle.pop(timeout: 5)
    pool.post(execution.new(lambda do
      observations << [ Thread.current, Current.user, Current.mcp_task_id, Current.agent_turn ]
    end))
    assert idle.pop(timeout: 5)
    assert_equal [ observations.pop(true), nil, nil, nil ], observations.pop(true)
  ensure
    pool&.shutdown
    pool&.wait_for_termination(5)
  end

  test "interleaved RubyLLM streams isolate lifecycle, user, task and turn even on cancellation" do
    @server = Perf::FakeLlmServer.new(stream_seconds: 0.3, chunks: 4).start
    results = Async do |parent|
      4.times.map { |i| parent.async { stream(i) } }.map(&:wait)
    end.wait
    assert_operator @server.peak_in_flight, :>, 1
    assert_equal :cancelled, results.first
    results.drop(1).each_with_index do |(content, chunks, observations), index|
      tag = "PERF-#{index + 1}"
      assert_equal Array.new(4) { |n| Perf::FakeLlmServer.piece(tag, n) }.join, content
      assert_equal content, chunks
      assert_equal [ [ tag, tag, tag, tag ] ], observations.uniq
    end
  ensure
    @server&.stop
  end

  test "a suspended agent returns idle leases but never releases an open transaction" do
    pool = Minitest::Mock.new
    pool.expect(:active_connection?, nil)
    pool.expect(:active_connection?, Struct.new(:transaction_open?).new(true))
    pool.expect(:active_connection?, Struct.new(:transaction_open?).new(false))
    pool.expect(:release_connection, true)
    Collavre::ApplicationRecord.stub(:connection_pool, pool) do
      Async do
        Wait.release_connection
        Current.set(agent_lifecycle: Object.new) { 3.times { Wait.release_connection } }
      end.wait
    end
    assert pool.verify
  end

  private

  def workers
    YAML.safe_load(ERB.new(Rails.root.join("config/queue.yml").read).result, aliases: true).dig("test", "workers")
  end

  def ai_worker
    workers.find { |worker| worker["queues"] == [ "ai_agents" ] }
  end

  def stream(index)
    tag = "PERF-#{index}"
    observations = []
    lifecycle = Object.new
    lifecycle.define_singleton_method(:record_activity!) do
      observations << [ tag, Current.user, Current.mcp_task_id, Current.agent_turn ]
      raise Collavre::CancelledError if index.zero?
    end
    Current.set(user: tag, agent_turn: tag, mcp_task_id: tag, agent_lifecycle: lifecycle) do
      chunks = +""
      reply = chat(tag).ask(tag) { |part| chunks << part.content.to_s }
      [ reply.content, chunks, observations ]
    end
  rescue Collavre::CancelledError
    :cancelled
  end

  def chat(tag)
    ctx = RubyLLM.context do |config|
      config.openai_api_base = @server.base_url
      config.openai_api_key = tag
      config.max_retries = 0
      config.faraday_adapter = Collavre::AiClient::StreamingAdapter
    end
    ctx.chat(model: "gpt-4o", provider: :openai, protocol: :chat_completions, assume_model_exists: true)
  end
end
