# frozen_string_literal: true

require "test_helper"

module Collavre
  class SystemSettingJevRoutingTest < ActiveSupport::TestCase
    test "jev routing defaults" do
      assert_equal 0.9, SystemSetting.jev_routing_high_confidence
      assert_equal 0.5, SystemSetting.jev_routing_action_threshold
      assert_equal 500, SystemSetting.jev_routing_timeout_ms
    end

    test "configured values are read and invalid ones fall back" do
      SystemSetting.create!(key: "jev_routing_high_confidence", value: "0.8")
      SystemSetting.create!(key: "jev_routing_action_threshold", value: "0.4")
      timeout = SystemSetting.create!(key: "jev_routing_timeout_ms", value: "750")
      assert_equal 0.8, SystemSetting.jev_routing_high_confidence
      assert_equal 0.4, SystemSetting.jev_routing_action_threshold
      assert_equal 750, SystemSetting.jev_routing_timeout_ms

      { "0" => 500, "fast" => 500, "-5" => 500, "60000" => SystemSetting::MAX_JEV_ROUTING_TIMEOUT_MS }.each do |value, expected|
        timeout.update!(value: value)
        assert_equal expected, SystemSetting.jev_routing_timeout_ms
      end
    end

    test "automatic rerouting is on until an administrator turns it off" do
      assert SystemSetting.routing_auto_reroute?
      setting = SystemSetting.create!(key: "routing_auto_reroute", value: "false")
      refute SystemSetting.routing_auto_reroute?
      setting.update!(value: "true")
      assert SystemSetting.routing_auto_reroute?
    end

    test "the action threshold is independent of none confidence" do
      SystemSetting.create!(key: "jev_routing_high_confidence", value: "0.6")
      SystemSetting.create!(key: "jev_routing_action_threshold", value: "0.7")

      assert_equal 0.7, SystemSetting.jev_routing_action_threshold
    end

    test "tier markers are nil until set and clear_all_cache forgets them" do
      assert_nil SystemSetting.llm_tier_markers(:deep)
      SystemSetting.insert_all([ { key: "llm_tier_deep_markers", value: "fable" } ])
      assert_nil SystemSetting.llm_tier_markers(:deep)

      SystemSetting.clear_all_cache
      assert_equal "fable", SystemSetting.llm_tier_markers(:deep)
      assert_nil SystemSetting.llm_tier_markers(:light)
    end

    test "clear_all_cache forgets the routing settings" do
      SystemSetting.jev_routing_timeout_ms
      SystemSetting.insert_all([ { key: "jev_routing_timeout_ms", value: "900" } ])
      assert_equal 500, SystemSetting.jev_routing_timeout_ms

      SystemSetting.clear_all_cache
      assert_equal 900, SystemSetting.jev_routing_timeout_ms
    end
  end
end
