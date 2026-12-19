require "test_helper"

module Collavre
  class ProviderFailureTest < ActiveSupport::TestCase
    test "stored category takes precedence only for the same attempt and reply" do
      task = Task.create!(name: "Failure", status: "running", agent: users(:one), trigger_event_payload: { "x" => 1 })
      comment = Struct.new(:id, :content).new(10, "connection refused")
      ProviderFailure.record(task, comment, "prompt_too_large", "old")
      assert_equal "infrastructure", ProviderFailure.for_reply(task.reload, comment)
      ProviderFailure.record(task, comment, "prompt_too_large", nil)
      assert_equal "prompt_too_large", ProviderFailure.for_reply(task.reload, comment)
      assert_equal 1, task.trigger_event_payload["x"]
      comment.id = 11
      assert_equal "infrastructure", ProviderFailure.for_reply(task, comment)
    end
  end
end
