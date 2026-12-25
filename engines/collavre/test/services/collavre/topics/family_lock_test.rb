# frozen_string_literal: true

require "test_helper"

module Collavre
  module Topics
    class FamilyLockTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @source = Creative.create!(description: "Source", user: @user)
        @target = Creative.create!(description: "Target", user: @user)
        @child = @source.topics.create!(name: "Child", user: @user)
        @parent = @source.topics.create!(name: "Parent", user: @user)
        @child.update!(parent_topic: @parent)
      end

      test "moving and deleting a parent both start by locking the family in id order" do
        move = -> { TopicMove.new(topic: @parent, target_creative: @target).call }
        destroy = -> { TopicDestroy.new(topic: @parent, source_creative: @target).call }

        [ move, destroy ].each do |operation|
          assert_match(/"parent_topic_id" = .+ ORDER BY "topics"."id" ASC/, first_topic_read(&operation))
        end
      end

      private

      def first_topic_read
        reads = []
        capture = ->(event) { reads << event.payload[:sql] if event.payload[:sql].match?(/\ASELECT .* FROM "topics"/m) }
        ActiveSupport::Notifications.subscribed(capture, "sql.active_record") { yield }
        reads.first
      end
    end
  end
end
