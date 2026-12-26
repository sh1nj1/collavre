# frozen_string_literal: true

require "test_helper"

module Collavre
  module AiAgent
    # History leaves out the messages this agent will answer in a turn of their
    # own, and nothing else.
    class MessageBuilderReservedCommentsTest < ActiveSupport::TestCase
      setup do
        @user, @agent = users(:one), users(:ai_bot)
        @creative = creatives(:tshirt)
        @topic = @creative.topics.create!(name: "Reserved", user: @user)
        @earlier = post("Earlier talk")
        @trigger = post("Check the logs")
        @task = task_for(@trigger, status: "running")
      end

      test "a waiting review request is left out until its own turn starts" do
        reply = post("Agent reply", user: @agent)
        review = post("Shorten it", quoted_comment: reply, review_type: "review")
        waiter = task_for(review)

        %w[queued pending suspended].each do |status|
          waiter.update_columns(status: status)
          assert_equal [ "Earlier talk", "Agent reply" ], history, status
        end

        waiter.update_columns(status: "done")
        assert_equal [ "Earlier talk", "Agent reply", "Shorten it" ], history
      end

      test "a waiting keep turn is left out" do
        keep = post("Keep going")
        task_for(keep, comment: { "keep_loop_generation" => 1 })

        assert_equal [ "Earlier talk" ], history
      end

      test "an ordinary waiting message stays visible" do
        task_for(post("Never mind"))

        assert_equal [ "Earlier talk", "Never mind" ], history
      end

      test "a waiting continuation does not hide the message it continues from" do
        task_for(@earlier, event: "async_approval", comment: { "keep_loop_generation" => 1 })

        assert_equal [ "Earlier talk" ], history
      end

      test "a message waiting for another agent stays visible" do
        other = User.create!(name: "Other agent", email: "other-agent@example.test", password: "password123",
          llm_vendor: "google", llm_model: "gemini-1.5-flash", searchable: true)
        task_for(post("Keep going"), agent: other, comment: { "keep_loop_generation" => 1 })

        assert_equal [ "Earlier talk", "Keep going" ], history
      end

      private

      def post(content, user: @user, **attributes)
        @creative.comments.create!(content: content, user: user, topic: @topic, skip_dispatch: true, **attributes)
      end

      def task_for(anchor, status: "queued", agent: @agent, event: "comment_created", comment: {})
        Task.create!(name: "Turn", status: status, agent: agent, creative: @creative, topic_id: @topic.id,
          trigger_event_name: event, trigger_event_payload: {
            "creative" => { "id" => @creative.id }, "topic" => { "id" => @topic.id },
            "comment" => { "id" => anchor.id, "content" => anchor.content }.merge(comment)
          })
      end

      def history
        MessageBuilder.new(agent: @agent, context: @task.trigger_event_payload, original_comment: @trigger, task: @task)
          .build[:messages].select { |message| message[:kind] == :chat_history }
          .map { |message| message.dig(:parts, 0, :text).delete_prefix("[#{@user.name}]: ") }
      end
    end
  end
end
