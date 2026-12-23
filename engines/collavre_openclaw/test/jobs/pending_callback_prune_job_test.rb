require "test_helper"

module CollavreOpenclaw
  class PendingCallbackPruneJobTest < ActiveJob::TestCase
    test "removes only expired callbacks" do
      user = users(:one)
      live = PendingCallback.create_for_request(user: user, creative_id: 1)
      expired = PendingCallback.create_for_request(user: user, creative_id: 1)
      expired.update!(expires_at: 1.minute.ago)

      PendingCallbackPruneJob.perform_now

      assert_equal [ live.id ], PendingCallback.where(id: [ live.id, expired.id ]).pluck(:id)
    end

    test "is scheduled in every queue environment" do
      schedules = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)

      %w[production desktop development].each do |environment|
        assert_equal "CollavreOpenclaw::PendingCallbackPruneJob",
                     schedules.dig(environment, "openclaw_pending_callback_prune", "class")
      end
    end
  end
end
