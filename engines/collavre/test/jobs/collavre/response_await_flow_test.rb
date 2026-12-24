# frozen_string_literal: true

require "test_helper"
require_relative "../../support/response_await_helper"

module Collavre
  # The whole round trip through the real jobs; only the model is scripted.
  class ResponseAwaitFlowTest < ActiveSupport::TestCase
    include ResponseAwaitHelper

    class ScriptedClient
      def initialize(&script) = @script = script
      def last_handoff_failed? = false
      def handed_off? = true

      def chat(contents, **)
        yield @script.call(contents)
      end
    end

    setup do
      setup_response_await
      @parent.destroy!
      Current.reset
    end
    teardown { teardown_response_await }

    test "parent delegates, child answers, parent resumes with the answer" do
      prompts = Hash.new { |hash, key| hash[key] = [] }
      factory = lambda do |**options|
        agent = options.dig(:context, :user)
        ScriptedClient.new do |contents|
          prompts[agent.id] << contents[:messages].last[:parts].filter_map { |part| part[:text] }.join("\n")
          next "Option B is best" if agent == @child_agent
          next "Final plan uses option B" if prompts[agent.id].size > 1

          post_message(await_response: true)
          "Waiting for the research"
        end
      end

      AiClient.stub(:new, factory) do
        AiAgentJob.perform_later(@parent_agent.id, "comment_created", @request.dispatch_payload.deep_stringify_keys)
        8.times { perform_enqueued_jobs(only: [ AiAgentJob, ResponseCallbackJob ]) }
      end

      assert_equal [ 2, 1 ], [ prompts[@parent_agent.id].size, prompts[@child_agent.id].size ]
      assert_includes prompts[@child_agent.id].sole, "Research the options"
      assert_includes prompts[@parent_agent.id].last, "Option B is best"
      parent, resumed = Task.where(agent: @parent_agent).order(:id).to_a
      assert_equal %w[done done], [ parent.status, resumed.status ]
      assert_equal "Final plan uses option B", @home.comments.order(:id).last.content
      assert_equal "a2a_response", resumed.trigger_event_name
    end
  end
end
