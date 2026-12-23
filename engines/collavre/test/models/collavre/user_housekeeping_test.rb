require "test_helper"

module Collavre
  class UserHousekeepingTest < ActiveSupport::TestCase
    test "agent_conf that is not a YAML mapping falls back to the defaults" do
      user = users(:one)

      [ "hello", "- a", "date: 2026-01-01", "a: &x 1\nb: *x", "a: [" ].each do |conf|
        user.agent_conf = conf
        assert_equal 50, user.parsed_agent_conf.dig("context", "chat_history"), conf
      end
    end

    test "failed logins counted by stale instances are not lost" do
      stale = 2.times.map { User.find(users(:one).id) }
      stale.each(&:record_failed_login!)

      assert_equal 2, users(:one).reload.failed_login_attempts
    end

    test "deleting a user keeps the snapshots they made in other people's creatives" do
      guest = User.create!(email: "snap@example.com", password: "password123", name: "Snap")
      creative = Creative.create!(user: users(:one), description: "Host")
      snapshot = CommentSnapshot.create!(creative: creative, user: guest, operation: "merge", comments_data: [ { "id" => 1 } ])

      guest.destroy!

      assert_nil snapshot.reload.user_id
    end
  end
end
