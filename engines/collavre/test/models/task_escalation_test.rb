require "test_helper"

module Collavre
  class TaskEscalationTest < ActiveSupport::TestCase
    test "escalation clears stop controls just like other terminal transitions" do
      task = Task.create!(name: "Escalation", agent: users(:one), status: "running")
      refreshed = false
      task.stub(:broadcast_stop_button_removal, -> { refreshed = true }) do
        task.update!(status: "escalated")
      end
      assert refreshed
    end
  end
end
