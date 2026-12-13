# frozen_string_literal: true

require "test_helper"

module Collavre
  module Orchestration
    class LlmTierTest < ActiveSupport::TestCase
      test "maps model families onto tiers" do
        {
          "claude-haiku-4-5" => :light,
          "gpt-4o-mini" => :light,
          "gemini-2.5-flash-lite" => :light,
          "gpt-4.1-nano" => :light,
          "claude-opus-4" => :deep,
          "claude-fable-5-2" => :deep,
          "claude-mythos-5-2" => :deep,
          "gpt-6.3" => :deep,
          "openai/GPT-6.3-codex" => :deep,
          "gpt-6.3-mini" => :light,
          "gpt-6.30" => :standard,
          "gpt-6.2" => :standard,
          "o3" => :deep,
          "gemini-2.5-pro" => :deep,
          "o3-deep-research" => :deep,
          "claude-sonnet-4-5" => :standard,
          "paperclip/claude_local" => :standard,
          "deepseek-chat" => :standard
        }.each { |model, tier| assert_equal tier, LlmTier.for(model), model }
      end

      test "a light marker wins over a deep one" do
        assert_equal :light, LlmTier.for("o3-mini")
      end

      test "a missing model is standard" do
        assert_equal :standard, LlmTier.for(nil)
      end

      test "an administrator's marker lists replace the defaults" do
        SystemSetting.create!(key: "llm_tier_deep_markers", value: "sonnet, gpt-7")
        SystemSetting.create!(key: "llm_tier_light_markers", value: "opus")

        assert_equal :deep, LlmTier.for("claude-sonnet-5-5")
        assert_equal :deep, LlmTier.for("gpt-7-codex")
        assert_equal :light, LlmTier.for("claude-opus-5-5")
        assert_equal :standard, LlmTier.for("claude-fable-5-2")
        assert_equal :standard, LlmTier.for("claude-haiku-5-5")
        assert_equal({ light: "opus", deep: "sonnet, gpt-7" }, LlmTier.marker_lists)
      end

      test "a blank setting falls back to the defaults" do
        SystemSetting.create!(key: "llm_tier_deep_markers", value: "")

        assert_equal :deep, LlmTier.for("claude-fable-5-2")
        assert_includes LlmTier.marker_lists[:deep], "fable"
        assert_equal %i[light deep], LlmTier.tiers
      end

      test "normalize tidies what an administrator typed" do
        assert_equal "fable, gpt-6.3, opus", LlmTier.normalize(" Fable,, GPT-6.3\n opus fable , -- ")
        assert_equal "", LlmTier.normalize(nil)
      end

      test "the fingerprint follows the lists in effect" do
        before = LlmTier.fingerprint
        assert_equal before, LlmTier.fingerprint

        SystemSetting.create!(key: "llm_tier_deep_markers", value: "sonnet")
        assert_not_equal before, LlmTier.fingerprint
      end
    end
  end
end
