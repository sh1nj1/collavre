# frozen_string_literal: true

require "test_helper"

module Collavre
  class ChangeRequestChannelTest < ActiveSupport::TestCase
    test "a provider subclass must supply the pull request URL" do
      assert_raises(NotImplementedError) { ChangeRequestChannel.new.pr_url }
    end

    test "state defaults to open and refuses unknown values" do
      channel = LocalPrChannel.new(config: { "pr_number" => 3 })
      assert_equal "open", channel.pr_state
      assert_raises(ArgumentError) { channel.pr_state = "merged_" }
      channel.pr_state = "merged"
      assert_equal "merged", channel.badge_state
    end

    test "a channel without an event source ignores events" do
      assert_nil LocalPrChannel.new.handle(event: "pull_request", payload: {})
    end

    test "lifecycle messages name the pull request" do
      channel = LocalPrChannel.new(config: { "pr_number" => 3 })
      assert_includes channel.closed_message("merged").message, I18n.t("collavre.channel.pr.state_merged")
      assert_includes channel.closed_message("closed_without_merge").message, I18n.t("collavre.channel.pr.state_closed")
      assert_includes channel.reopened_message.message, "/change_requests/3"
      assert_equal "PR #3", channel.attached_message.label
    end
  end
end
