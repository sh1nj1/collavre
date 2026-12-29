# frozen_string_literal: true

require "test_helper"

module Collavre
  module Orchestration
    # An agent's reply that hands work to this agent ("@agent: please fix") is a
    # request of its own. A turn that only saw it as chat history was answering
    # something else, so it must not use up the request's own turn.
    class A2aHandoffDeliveryTest < ActiveSupport::TestCase
      setup do
        @user, @agent = users(:one), users(:ai_bot)
        @creative = creatives(:tshirt)
        @agent.update!(searchable: true, routing_expression: "true",
          endpoint_health_status: :online, endpoint_health_checked_at: Time.current)
        @peer = User.create!(name: "Peer agent", email: "peer-agent@example.test", password: "password123",
          llm_vendor: "google", llm_model: "gemini-1.5-flash", searchable: true)
        [ @agent, @peer ].each do |agent|
          CreativeShare.find_or_create_by!(creative: @creative, user: agent).update!(permission: "feedback")
        end
        @topic = @creative.topics.create!(name: "Handoff", user: @user)
        ResourceTracker.for(@agent).reset!
      end

      teardown { ResourceTracker.for(@agent).reset! }

      test "a request handed over while another turn runs keeps its own turn" do
        review = post("@#{@agent.name}: fix the two matching bugs", user: @peer)
        screenshot = post("Show me a screenshot")
        turn = task_for(screenshot, status: "running", "merged_comment_ids" => [ review.id ])
        request = post("Here it is.\n\n@#{@agent.name}: also add the missing tests", user: @peer)
        waiter = task_for(request, status: "queued")
        assemble(turn, screenshot)

        turn.update!(status: "done")
        with_queued_jobs { AgentOrchestrator.dequeue_next_for_topic(@topic.id, @creative.id) }

        assert_equal "pending", waiter.reload.status
        assert_equal request.id, waiter.trigger_event_payload.dig("comment", "id")
      end

      test "a handoff dispatched after the running turn read it is queued" do
        anchor = post("Show me a screenshot")
        request = post("@#{@agent.name}: add the missing tests", user: @peer)
        assemble(task_for(anchor, status: "running"), anchor)

        AgentOrchestrator.dispatch("comment_created", payload_for(request))

        waiter = Task.find_by(agent: @agent, topic_id: @topic.id, status: "queued")
        assert_equal request.id, waiter&.trigger_comment_id
      end

      test "the running turn still sees the handoff as context" do
        anchor = post("Show me a screenshot")
        post("@#{@agent.name}: add the missing tests", user: @peer)

        texts = build(task_for(anchor, status: "running"), anchor)[:messages]
          .select { |message| message[:kind] == :chat_history }.map { |message| message.dig(:parts, 0, :text) }

        assert texts.any? { |text| text.include?("add the missing tests") }
      end

      test "agent messages that ask this agent for nothing are still covered by the turn that read them" do
        anchor = post("Show me a screenshot")
        read = [
          post("Build finished", user: @peer),
          post("@#{@peer.name}: noted", user: @peer),
          post("> @#{@agent.name}: quoted request", user: @peer)
        ]
        turn = task_for(anchor, status: "running")
        assemble(turn, anchor)

        assert_equal read.map(&:id), DeliveryRecord.ids_in(turn.reload.trigger_event_payload)
      end

      test "a turn that answers several messages is told to handle each of them" do
        review = post("@#{@agent.name}: fix the two matching bugs", user: @peer)
        screenshot = post("Show me a screenshot")
        turn = task_for(screenshot, status: "running", "merged_comment_ids" => [ review.id ])

        trigger = build(turn, screenshot)[:messages].find { |message| message[:kind] == :trigger }.dig(:parts, 0, :text)

        assert_operator trigger.index(InternalPrompt.fetch(:merged_messages, count: 2)), :<, trigger.index("fix the two matching bugs")
      end

      test "a turn that answers one message carries no such line" do
        anchor = post("Show me a screenshot")

        trigger = build(task_for(anchor, status: "running"), anchor)[:messages].find { |message| message[:kind] == :trigger }

        assert_equal "[#{@user.name}]: Show me a screenshot", trigger.dig(:parts, 0, :text)
      end

      private

      def with_queued_jobs
        original = ActiveJob::Base.queue_adapter
        ActiveJob::Base.queue_adapter = :test
        yield
      ensure
        ActiveJob::Base.queue_adapter = original
      end

      def post(content, user: @user)
        @creative.comments.create!(content: content, user: user, topic: @topic, skip_dispatch: true)
      end

      def payload_for(comment)
        {
          "creative" => { "id" => @creative.id }, "topic" => { "id" => @topic.id },
          "sender" => { "id" => comment.user_id, "name" => comment.user.name },
          "chat" => { "content" => comment.content }, "workspace_user_id" => @user.id,
          "comment" => { "id" => comment.id, "content" => comment.content, "user_id" => comment.user_id }
        }
      end

      def task_for(comment, status:, **payload)
        Task.create!(name: "Turn", status: status, agent: @agent, creative: @creative, topic_id: @topic.id,
          trigger_event_name: "comment_created", trigger_event_payload: payload_for(comment).merge(payload.stringify_keys))
      end

      def build(turn, anchor)
        AiAgent::MessageBuilder.new(agent: @agent, context: turn.trigger_event_payload, original_comment: anchor, task: turn).build
      end

      def assemble(turn, anchor)
        resolved = AiAgent::SessionContextResolver.new(
          agent: @agent, messages_data: build(turn, anchor), system_prompt: "prompt"
        ).resolve
        DeliveryRecord.record!(turn, resolved)
      end
    end
  end
end
