# frozen_string_literal: true

# Runs tests against either source of comment action state.
module CommentActionReads
  extend ActiveSupport::Concern

  class_methods do
    # Defines the test once per source.
    def test_both_reads(name, &block)
      { "comments" => false, "comment_actions" => true }.each do |source, enabled|
        test("#{name} (reading #{source})") do
          with_comment_action_reads(enabled) { instance_exec(&block) }
        end
      end
    end
  end

  def with_comment_action_reads(value)
    original = ENV["COMMENT_ACTIONS_READ_ENABLED"]
    ENV["COMMENT_ACTIONS_READ_ENABLED"] = value&.to_s
    yield
  ensure
    ENV["COMMENT_ACTIONS_READ_ENABLED"] = original
  end
end
