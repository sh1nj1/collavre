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

      test "the card waits in the requester's Needs attention list until they answer" do
        card = ask_and_deliver(title: "Release plan")

        attention = InboxAttention.find_by!(source_comment: card)
        assert_equal [ "question", "pending", @user, @agent ],
          [ attention.kind, attention.state, attention.recipient, attention.actor ]
        assert_equal [ @creative, @topic ], [ attention.source_creative, attention.source_topic ]
        assert_equal 1, InboxAttention.waiting_count_for(@user)
        assert_includes attention.inbox_comment.content, "Release plan"

        @topic.comments.create!(creative: @creative, user: @user, content: "PostgreSQL", skip_dispatch: true)
        assert_equal %w[done replied], attention.reload.slice(:state, :resolved_via).values
      end

      test "answering from the inbox reaches the topic and settles the card" do
        attention = InboxAttention.find_by!(source_comment: ask_and_deliver)
        inbox = Creative.inbox_for(@user)
        reply = inbox.comments.build(topic: inbox.system_topic, user: @user, content: "PostgreSQL")

        assert InboxReplyService.save(reply, alarm_id: attention.inbox_comment_id)
        assert_equal "PostgreSQL", @topic.comments.order(:id).last.content
        assert_equal "replied", attention.reload.resolved_via
      end

      test "a requester who has the topic open is still asked" do
        CommentPresenceStore.stub(:list, [ @user.id ]) do
          assert InboxAttention.exists?(source_comment: ask_and_deliver, recipient: @user)
        end
      end

      test "the asked person gets one notification while other members get the ordinary one" do
        member = share_with("Member", :write)
        card = ask_and_deliver(questions: [ { "question" => "@#{@user.name}: which database?" } ])

        notices = Comment.where(quoted_comment: card, user_id: nil)
        assert_equal [ Creative.inbox_for(@user), Creative.inbox_for(member) ].map(&:id).sort,
          notices.pluck(:creative_id).sort
        assert_equal [ @user ], InboxAttention.where(source_comment: card).map(&:recipient)
      end

      test "an anchor written by an agent asks the person it works for" do
        requester = share_with("Requester", :feedback)
        @anchor.update_columns(user_id: @agent.id)
        payload = @anchor.reload.dispatch_payload

        @task.update!(trigger_event_payload: payload.merge(workspace_user_id: requester.id))
        assert_equal requester, asked_person

        @task.update!(trigger_event_payload: payload.merge(workspace_user_id: nil),
                      usage_attribution: { "requester_ids" => [ requester.id ] })
        assert_equal requester, asked_person
      end

      test "a merged turn without one principal asks the author of its trigger message" do
        author = share_with("Author", :feedback)
        @anchor.update_columns(user_id: author.id)
        @task.update!(trigger_event_payload: @anchor.reload.dispatch_payload.merge(workspace_user_id: nil),
                      usage_attribution: { "requester_ids" => [ @user.id, author.id ] })

        assert_equal author, asked_person
      end

      test "falls back to the creative owner when nobody else can answer" do
        stranger = User.create!(name: "Stranger", email: "stranger@test.test", password: "password123")
        @anchor.update_columns(user_id: @agent.id)
        @task.update!(trigger_event_payload: @anchor.reload.dispatch_payload, usage_attribution: {})
        assert_equal @user, asked_person

        @task.update!(usage_attribution: { "requester_ids" => [ stranger.id ] })
        assert_equal @user, asked_person
      end

      test "a card without a person to ask is still posted" do
        @anchor.update_columns(user_id: @agent.id)
        @creative.update_columns(user_id: @agent.id)
        @task.update!(trigger_event_payload: @anchor.reload.dispatch_payload, usage_attribution: {})

        assert_not InboxAttention.exists?(source_comment: ask_and_deliver)
      end

      test "a requester who loses access before delivery does not receive the questions" do
        requester = share_with("Requester", :feedback)
        @task.update!(trigger_event_payload: @anchor.dispatch_payload.merge(workspace_user_id: requester.id))
        share = CreativeShare.find_by!(creative: @creative, user: requester)

        card = ask_and_deliver { share.destroy! }

        assert_not InboxAttention.exists?(source_comment: card)
        assert_not Comment.exists?(quoted_comment: card, creative: Creative.inbox_for(requester))
      end

      test "a requester downgraded to read before delivery is not asked" do
        requester = share_with("Requester", :feedback)
        @task.update!(trigger_event_payload: @anchor.dispatch_payload.merge(workspace_user_id: requester.id))
        share = CreativeShare.find_by!(creative: @creative, user: requester)

        card = ask_and_deliver { share.update!(permission: :read) }

        assert_not InboxAttention.exists?(source_comment: card)
        assert_not Comment.exists?(quoted_comment: card, creative: Creative.inbox_for(requester))
      end

      # The block runs after the card is posted, while its notification is queued.
      def ask_and_deliver(**args)
        previous = ActiveJob::Base.queue_adapter
        ActiveJob::Base.queue_adapter = :test
        result = nil
        result = ask(**args)
        yield if block_given?
        perform_enqueued_jobs(only: CommentNotificationJob)
        Comment.find(result.fetch(:comment_id))
      ensure
        ActiveJob::Base.queue_adapter = previous
      end

      def asked_person
        InboxAttention.find_by(source_comment: ask_and_deliver)&.recipient
      end

      def share_with(name, permission)
        User.create!(name: name, email: "#{name.downcase}@test.test", password: "password123").tap do |user|
          CreativeShare.create!(creative: @creative, user: user, permission: permission)
        end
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
