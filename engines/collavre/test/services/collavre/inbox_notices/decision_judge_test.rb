# frozen_string_literal: true

require "test_helper"
require "ostruct"

module Collavre
  module InboxNotices
    class DecisionJudgeTest < ActiveSupport::TestCase
      SETTINGS = { typesafe_api_key: "ts-key", typesafe_api_base: "https://typesafe.example" }.freeze

      setup do
        @creative = creatives(:tshirt)
        @comment = @creative.comments.create!(user: users(:ai_bot), content: "Original", skip_dispatch: true)
      end

      test "missing credentials raise before any client is built" do
        IntegrationSettings::Resolver.stub(:get, nil) do
          AiClient.stub(:new, ->(**) { flunk "no client expected" }) do
            assert_raises(DecisionJudge::MissingCredentialsError) { DecisionJudge.new(@comment, "Merge?").probability }
          end
        end
      end

      test "asks once, without retries, within 30 seconds, billed to the system" do
        seen = nil
        probability = with_judge(0.8, ->(request) { seen = request }) do
          assert_difference -> { LlmUsage.count }, 1 do
            DecisionJudge.new(@comment, "Shall I merge it?").probability
          end
        end

        assert_equal 0.8, probability
        assert_equal [ 30, 0 ], seen.values_at(:timeout, :retries)
        assert_equal "Shall I merge it?", seen.dig(:input, :input, "message")
        assert_equal @comment.topic.name, seen.dig(:input, :input, "topic")
        assert_nil LlmUsage.order(:id).last.agent_id
      end

      test "a long message keeps its beginning and its end, where a decision is usually asked for" do
        seen = nil
        with_judge(0.8, ->(request) { seen = request }) do
          DecisionJudge.new(@comment, "START#{'x' * 20_000}Merge it?").probability
        end

        text = seen.dig(:input, :input, "message")
        assert text.start_with?("START")
        assert text.end_with?("Merge it?")
        assert_operator text.length, :<, 9_000
      end

      private

      def with_judge(probability, observer, &block)
        config = RubyLLM.config.dup
        config.max_retries = 3
        context = OpenStruct.new(config: config)
        context.define_singleton_method(:judge) do |input, **|
          observer.call(input: input, timeout: config.request_timeout, retries: config.max_retries)
          OpenStruct.new(answers: { needs_person: RubyLLM::Probability.new(probability: probability) },
                         tokens: RubyLLM::Tokens.new(input: 20, output: 2))
        end
        factory = ->(&setup) { setup.call(config); context }
        IntegrationSettings::Resolver.stub(:get, ->(key) { SETTINGS[key] }) do
          RubyLLM.stub(:context, factory, &block)
        end
      end
    end
  end
end
