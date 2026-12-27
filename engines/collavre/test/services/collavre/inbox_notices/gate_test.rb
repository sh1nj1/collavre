# frozen_string_literal: true

require "test_helper"

module Collavre
  module InboxNotices
    # Exercised through Comment#deliver_notifications, the only caller.
    class GateTest < ActiveSupport::TestCase
      FakeJudge = Struct.new(:answer, :calls) do
        def probability
          self.calls += 1
          answer.is_a?(Exception) ? raise(answer) : answer
        end
      end

      setup do
        @previous_adapter = ActiveJob::Base.queue_adapter
        ActiveJob::Base.queue_adapter = :test
        @owner = users(:one)
        @agent = users(:ai_bot)
        @creative = Creative.create!(user: @owner, description: "Notices")
        @topic = @creative.topics.create!(name: "Work", user: @owner)
      end

      teardown { ActiveJob::Base.queue_adapter = @previous_adapter }

      test "a channel event stays in its topic, in every mode" do
        %w[disabled trial enabled].each do |mode|
          judge_mode(mode)
          assert_equal [ 0, 0 ], deliver(post(users(:channel_bot), "CI failed"), 0.9), mode
        end
      end

      test "a channel event that mentions a person still reaches them" do
        @owner.update!(searchable: true)

        assert_equal [ 1, 0 ], deliver(post(users(:channel_bot), "@#{@owner.name}: CI failed"), 0.9)
      end

      test "a person's message is delivered without judging" do
        judge_mode("enabled")

        assert_equal [ 1, 0 ], deliver(post(users(:two), "Hello"), 0.0)
      end

      test "the answer to a person's request is delivered without judging" do
        judge_mode("enabled")
        request = post(@owner, "Fix it")
        task = Task.create!(name: "Turn", agent: @agent, creative: @creative, topic_id: @topic.id, status: "done",
                            trigger_event_payload: request.dispatch_payload.deep_stringify_keys)

        assert_equal [ 1, 0 ], deliver(post(@agent, "Fixed", task: task), 0.0)
      end

      test "question cards, action requests and AI errors are delivered without judging" do
        judge_mode("enabled")
        card = QuestionCard.normalize(questions: [ { "question" => "Which one?" } ])

        assert_equal [ 1, 0 ], deliver(post(@agent, "Which one?", question_card: card), 0.0)
        assert_equal [ 1, 0 ], deliver(post(@agent, "Run it", action: { action: "run" }.to_json), 0.0)
        assert_equal [ 1, 0 ], deliver(post(@agent, "#{ProviderFailure::BANNER} boom"), 0.0)
      end

      test "enabled delivers other agent messages only when a person is needed" do
        judge_mode("enabled")

        assert_equal [ 1, 1 ], deliver(post(@agent, "Only the merge decision is left."), 0.9)
        assert_equal [ 1, 1 ], deliver(post(@agent, "Borderline"), Gate::THRESHOLD)
        assert_equal [ 0, 1 ], deliver(post(@agent, "No new errors."), 0.1)
      end

      test "trial delivers everything and records what enabled would have done" do
        assert_equal "trial", SystemSetting.inbox_notice_judge
        comment = post(@agent, "No new errors.")

        assert_equal [ 1, 1 ], deliver(comment, 0.1)
        log = comment.activity_logs.find_by!(activity: Gate::ACTIVITY).log
        assert_equal [ "trial", false, 0.1, comment.notification_revision ], log.values_at("mode", "notify", "probability", "revision")
      end

      test "disabled delivers without judging" do
        judge_mode("disabled")

        assert_equal [ 1, 0 ], deliver(post(@agent, "No new errors."), 0.1)
      end

      test "a failed judge delivers and records the error class only" do
        judge_mode("enabled")
        comment = post(@agent, "No new errors.")

        assert_equal [ 1, 1 ], deliver(comment, Faraday::TimeoutError.new("secret text"))
        log = comment.activity_logs.find_by!(activity: Gate::ACTIVITY).log
        assert_equal [ true, "Faraday::TimeoutError" ], log.values_at("notify", "error")
        refute_includes log.to_json, "secret text"
      end

      test "an unconfigured judge delivers and records nothing" do
        judge_mode("enabled")
        comment = post(@agent, "No new errors.")

        assert_equal [ 1, 1 ], deliver(comment, DecisionJudge::MissingCredentialsError.new("none"))
        assert_empty comment.activity_logs
      end

      test "a repeated job reuses the decision, and an edited message is judged again" do
        judge_mode("enabled")
        comment = post(@agent, "No new errors.")
        deliver(comment, 0.1)

        assert_equal [ 0, 0 ], deliver(comment, 0.9)
        comment.update!(content: "Merge it?")
        assert_equal [ 1, 1 ], deliver(comment, 0.9)
      end

      test "a failure to record the decision does not stop delivery" do
        judge_mode("enabled")
        comment = post(@agent, "Merge it?")

        ActivityLog.stub(:create!, ->(*) { raise ActiveRecord::ActiveRecordError, "down" }) do
          assert_equal [ 1, 1 ], deliver(comment, 0.9)
        end
      end

      test "a mention is delivered before the judge is asked" do
        @owner.update!(searchable: true)
        CreativeShare.create!(creative: @creative, user: users(:two), permission: :write, shared_by: @owner)
        comment = post(@agent, "@#{@owner.name}: check this")
        notices = Creative.inbox_for(@owner).comments.where(quoted_comment: comment)
        seen = nil
        judge = Object.new
        judge.define_singleton_method(:probability) { seen = notices.count; 0.9 }

        %w[created ai_completion].each_with_index do |kind, index|
          ActivityLog.where(comment: comment).delete_all
          DecisionJudge.stub(:new, ->(*) { judge }) { comment.deliver_notifications(kind, comment.notification_event) }
          assert_equal index + 1, seen, kind
        end
      end

      test "nothing is judged when nobody would be notified" do
        CommentPresenceStore.add(@creative.id, @owner.id)

        assert_equal [ 0, 0 ], deliver(post(@agent, "No new errors."), 0.9)
      ensure
        CommentPresenceStore.remove(@creative.id, @owner.id)
      end

      private

      def judge_mode(value)
        SystemSetting.find_or_initialize_by(key: "inbox_notice_judge").update!(value: value)
      end

      def post(user, content, **attributes)
        @creative.comments.create!(user: user, content: content, topic: @topic, skip_dispatch: true, **attributes)
      end

      # @return [Array(Integer, Integer)] new inbox notices, judge calls
      def deliver(comment, answer)
        judge = FakeJudge.new(answer, 0)
        inbox = Creative.inbox_for(@owner)
        before = inbox.comments.count
        DecisionJudge.stub(:new, ->(*) { judge }) do
          comment.deliver_notifications("created", comment.notification_event)
        end
        [ inbox.comments.count - before, judge.calls ]
      end
    end
  end
end
