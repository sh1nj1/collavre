# frozen_string_literal: true

require "test_helper"

module Collavre
  module AiAgent
    class PromptLocaleTest < ActiveSupport::TestCase
      Agent = Struct.new(:locale)

      test "uses the agent's locale whatever the ambient locale is" do
        I18n.with_locale(:en) do
          assert_equal "ko", PromptLocale.with(Agent.new("ko")) { I18n.locale.to_s }
          assert_equal :en, I18n.locale
        end
      end

      test "falls back to the default locale without a usable agent locale" do
        I18n.with_locale(:ko) do
          [ Agent.new(nil), Agent.new(""), Agent.new("xx"), nil ].each do |agent|
            assert_equal I18n.default_locale, PromptLocale.with(agent) { I18n.locale }
          end
        end
      end

      test "a Claude Channel trigger reads the same under any ambient locale" do
        agent = users(:ai_bot)
        context = { "comment" => { "content" => "hello" },
                    Orchestration::ResumeContext::KEY => { "reason" => "quota", "attempt" => 1 } }
        render = ->(ambient) { I18n.with_locale(ambient) { ClaudeChannelAdapter.trigger_content(context, agent) } }

        assert_equal render.call(:en), render.call(:ko)
        assert_includes render.call(:ko), "your usage limit was reached"
        assert_includes render.call(:ko), "hello"
      end
    end
  end
end
