# frozen_string_literal: true

require "test_helper"

module Collavre
  module Tools
    class QuestionCardServiceTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @agent = users(:ai_bot)
        @agent.update!(created_by_id: @user.id, tools: [ "question_card" ])
        @creative = Creative.create!(description: "Plan", user: @user)
        CreativeShare.create!(creative: @creative, user: @agent, permission: "feedback")
        @topic = @creative.main_topic
        @anchor = @creative.comments.create!(topic: @topic, user: @user, content: "Plan a release", skip_dispatch: true)
        @task = Task.create!(name: "Plan", agent: @agent, creative: @creative, topic_id: @topic.id,
                             status: "running", trigger_event_payload: @anchor.dispatch_payload)
        Current.user = @agent
      end

      teardown { Current.reset }

      QUESTIONS = [
        { "question" => "Which database?", "header" => "Database",
          "options" => [ { "label" => "PostgreSQL", "recommended" => true }, "SQLite" ] },
        { "question" => "Anything else?" }
      ].freeze

      def ask(questions: QUESTIONS, **args)
        QuestionCardService.new.call(questions: questions, task_id: @task.id, **args)
      end

      def invalid_task = I18n.t("collavre.question_card.errors.invalid_task")

      test "posts the card as the agent's message in the task topic" do
        result = assert_difference(-> { @topic.comments.count }, 1) { ask(title: "Release plan") }

        comment = Comment.find(result[:comment_id])
        assert_equal "posted", result[:status]
        assert_equal 2, result[:question_count]
        assert_equal I18n.t("collavre.question_card.posted"), result[:instruction]
        assert_equal [ @agent, @topic, @creative ], [ comment.user, comment.topic, comment.creative ]
        assert_equal "Release plan", comment.question_card["title"]
        assert_equal %w[single_choice text], comment.question_card["questions"].pluck("type")
        assert_equal QuestionCard.markdown(comment.question_card), comment.content
        assert @task.reload.running?
      end

      test "the agent's creator may post for the agent, but not a stranger" do
        Current.user = @user
        assert_equal "posted", ask[:status]

        Current.user = users(:two)
        assert_equal invalid_task, ask[:error]
        Current.user = nil
        assert_equal invalid_task, ask[:error]
      end

      test "needs a running task with a topic of its creative" do
        assert_equal invalid_task, QuestionCardService.new.call(questions: QUESTIONS)[:error]
        assert_equal invalid_task, QuestionCardService.new.call(questions: QUESTIONS, task_id: 0)[:error]

        @task.update!(topic_id: nil)
        assert_equal invalid_task, ask[:error]
        @task.update!(topic_id: @topic.id, status: "done")
        assert_equal invalid_task, ask[:error]
      end

      test "a native agent turn asks without naming its task" do
        Current.agent_turn = { task: @task }

        result = QuestionCardService.new.call(questions: QUESTIONS)

        assert_equal @topic, Comment.find(result[:comment_id]).topic
      end

      test "follows the agent's tool selection and feedback permission" do
        @agent.update!(tools: [ "topic_messages" ])
        assert_match "question_card", ask[:error]

        @agent.update!(tools: [ "question_card" ])
        CreativeShare.where(creative: @creative, user: @agent).destroy_all
        assert ask[:error].present?
        assert_equal 1, @topic.comments.count
      end

      test "reports invalid questions without posting" do
        result = assert_no_difference(-> { Comment.count }) { ask(questions: [ { "question" => "" } ]) }

        assert_equal I18n.t("collavre.question_card.errors.question_required", number: 1), result[:error]
      end

      test "is discoverable and runnable through the meta tool" do
        meta = ::Tools::MetaToolService.new
        params = meta.call(action: "get", tool_name: "question_card").fetch(:tool).fetch(:params)
        assert_equal %w[questions title task_id], params.map { |param| param[:name].to_s }

        result = meta.call(action: "run", tool_name: "question_card",
                           arguments: { "questions" => QUESTIONS, "task_id" => @task.id })
        assert_equal "posted", result.dig(:result, :status)
        assert_not QuestionCardService.requires_approval?
      end
    end
  end
end
