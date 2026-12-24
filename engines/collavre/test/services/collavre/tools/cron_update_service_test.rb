# frozen_string_literal: true

require "test_helper"

module Collavre
  module Tools
    class CronUpdateServiceTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @creative = creatives(:tshirt)
        Current.user = @user

        @task = SolidQueue::RecurringTask.create!(
          key: "cron_#{@creative.id}_updatetest",
          class_name: "Collavre::CronActionJob",
          schedule: "0 9 * * *",
          static: false,
          description: "Original description",
          arguments: [ {
            creative_id: @creative.id,
            agent_id: @user.id,
            message: "original message"
          } ]
        )
      end

      teardown do
        SolidQueue::RecurringTask.where(static: false).destroy_all
        Current.user = nil
      end

      test "updates schedule" do
        result = CronUpdateService.new.call(key: @task.key, schedule: "0 10 * * *")
        assert result[:success]

        task = SolidQueue::RecurringTask.find_by(key: @task.key)
        assert_equal "0 10 * * *", task.schedule
      end

      test "updates message in arguments" do
        result = CronUpdateService.new.call(key: @task.key, message: "new message")
        assert result[:success]

        task = SolidQueue::RecurringTask.find_by(key: @task.key)
        args = task.arguments.first
        assert_equal "new message", args[:message] || args["message"]
      end

      test "a changed message records its writer" do
        CronUpdateService.new.call(key: @task.key, message: "new message")
        assert_equal @user.id, cron_arguments["message_author_id"]

        Current.user = users(:ai_bot)
        CreativeShare.create!(creative: @creative.effective_origin, user: users(:ai_bot), permission: :write)
        CronUpdateService.new.call(key: @task.key, message: "agent message")
        assert_equal users(:ai_bot).id, cron_arguments["message_author_id"]
      end

      test "edits that leave the message alone keep its writer" do
        @task.update!(arguments: [ @task.arguments.first.merge(message_author_id: 42) ])

        CronUpdateService.new.call(key: @task.key, schedule: "0 10 * * *", paused: true)
        CronUpdateService.new.call(key: @task.key, message: "original message")

        assert_equal 42, cron_arguments["message_author_id"]
      end

      test "a message written with a person's MCP token is not credited to that person" do
        Current.set(user: @user, mcp_request: true) do
          CronUpdateService.new.call(key: @task.key, message: "from some agent")
        end

        assert cron_arguments.key?("message_author_id")
        assert_nil cron_arguments["message_author_id"]
      end

      def cron_arguments
        SolidQueue::RecurringTask.find_by(key: @task.key).arguments.first.stringify_keys
      end

      test "updates description" do
        result = CronUpdateService.new.call(key: @task.key, description: "Updated desc")
        assert result[:success]

        task = SolidQueue::RecurringTask.find_by(key: @task.key)
        assert_equal "Updated desc", task.description
      end

      test "rejects invalid schedule" do
        result = CronUpdateService.new.call(key: @task.key, schedule: "invalid")
        assert result[:error]
        assert_match(/Invalid cron schedule/, result[:error])

        # Schedule should not have changed
        task = SolidQueue::RecurringTask.find_by(key: @task.key)
        assert_equal "0 9 * * *", task.schedule
      end

      test "returns error for nonexistent key" do
        result = CronUpdateService.new.call(key: "nonexistent_key_xyz")
        assert result[:error]
      end

      test "does not update static tasks" do
        static_task = SolidQueue::RecurringTask.create!(
          key: "static_update_test",
          class_name: "Collavre::StuckDetectorJob",
          schedule: "0 9 * * *",
          static: true
        )

        result = CronUpdateService.new.call(key: "static_update_test", schedule: "0 10 * * *")
        assert result[:error]
      ensure
        static_task&.destroy
      end

      test "pauses and resumes a job while preserving its arguments" do
        result = CronUpdateService.new.call(key: @task.key, paused: true)
        assert result[:success]
        assert_equal true, result[:paused]
        args = @task.reload.arguments.first.stringify_keys
        assert_equal true, args["paused"]
        assert_equal "original message", args["message"]

        result = CronUpdateService.new.call(key: @task.key, message: "edited while paused")
        assert_equal true, result[:paused]
        assert_equal true, @task.reload.arguments.first.stringify_keys["paused"]

        result = CronUpdateService.new.call(key: @task.key, paused: false)
        assert_equal false, result[:paused]
        args = @task.reload.arguments.first.stringify_keys
        assert_not args.key?("paused")
        assert_equal "edited while paused", args["message"]
      end

      test "leaves arguments untouched when neither message nor paused changes" do
        CronUpdateService.new.call(key: @task.key, paused: false)

        assert_equal "original message", @task.reload.arguments.first.stringify_keys["message"]
        assert_not @task.arguments.first.stringify_keys.key?("paused")
      end

      test "merges a message edit into arguments committed after the task was loaded" do
        stale = SolidQueue::RecurringTask.find(@task.id)
        @task.update!(arguments: [ @task.arguments.first.merge("paused" => true) ])

        result = SolidQueue::RecurringTask.stub(:find_by, stale) do
          CronUpdateService.new.call(key: @task.key, message: "edited concurrently")
        end

        assert_equal true, result[:paused]
        args = @task.reload.arguments.first.stringify_keys
        assert_equal true, args["paused"]
        assert_equal "edited concurrently", args["message"]
      end

      test "returns validation errors when the task cannot be saved" do
        task = SolidQueue::RecurringTask.find(@task.id)
        result = task.stub(:save, false) do
          SolidQueue::RecurringTask.stub(:find_by, task) do
            CronUpdateService.new.call(key: @task.key, message: "never saved")
          end
        end

        assert_equal "Failed to update cron job", result[:error]
      end
    end
  end
end
