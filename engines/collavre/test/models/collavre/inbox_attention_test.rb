# frozen_string_literal: true

require "test_helper"

module Collavre
  class InboxAttentionTest < ActiveSupport::TestCase
    setup do
      @owner = users(:one)
      @agent = users(:two)
      @agent.update!(llm_vendor: "openai")
      @creative = Creative.create!(user: @owner, description: "Release planning")
      @topic = @creative.topics.create!(name: "Work", user: @owner)
      @inbox = Creative.inbox_for(@owner)
      @previous_adapter = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
    end

    teardown do
      ActiveJob::Base.queue_adapter = @previous_adapter
    end

    test "an approval request becomes a pending approval attention for the approver" do
      source = approval_request
      attention = InboxAttention.find_by!(source_comment: source)

      assert_equal "approval", attention.kind
      assert_equal "pending", attention.state
      assert_equal @owner, attention.recipient
      assert_equal @agent, attention.actor
      assert_equal @creative, attention.source_creative
      assert_equal @topic, attention.source_topic
      assert_equal @inbox, attention.inbox_comment.creative
      assert_equal attention, attention.inbox_comment.inbox_attention
      assert_equal 1, InboxAttention.waiting_count_for(@owner)
      assert_equal 0, InboxAttention.waiting_count_for(nil)
    end

    test "a mention that quotes its subject is a question or a review" do
      subject = @topic.comments.create!(creative: @creative, user: @owner, content: "Draft")

      question = mention(quoted_comment: subject, review_type: :question)
      review = mention(quoted_comment: subject)

      assert_equal "question", InboxAttention.find_by!(source_comment: question).kind
      assert_equal "review", InboxAttention.find_by!(source_comment: review).kind
    end

    test "a question card needs attention even while present and closes on reply" do
      card = QuestionCard.normalize(questions: [ { "question" => "When?" } ], title: nil)
      source = CommentPresenceStore.stub(:list, [ @owner.id ]) do
        deliver do
          @topic.comments.create!(creative: @creative, user: @agent, content: QuestionCard.markdown(card),
            question_card: card, skip_dispatch: true)
        end
      end

      attention = InboxAttention.find_by!(source_comment: source, recipient: @owner)
      assert_equal "question", attention.kind
      assert_equal "pending", attention.state
      @topic.comments.create!(creative: @creative, user: @owner, content: "Tomorrow", skip_dispatch: true)
      assert attention.reload.done?
    end

    test "a question card mentioning its recipient needs attention only once" do
      card = QuestionCard.normalize(questions: [ { "question" => "When?" } ], title: nil)
      source = mention(question_card: card)

      assert_equal [ "question" ], InboxAttention.where(source_comment: source, recipient: @owner).pluck(:kind)
    end

    test "a plain mention stays an ordinary notification" do
      report = nil
      assert_no_difference -> { InboxAttention.count } do
        report = mention
      end

      assert @inbox.comments.exists?(quoted_comment_id: report.id)
    end

    test "an AI recipient is never given an attention" do
      reviewer = User.create!(name: "Reviewer Bot", email: "reviewer-bot@test.test", password: "password123",
        llm_vendor: "openai", searchable: true)
      CreativeShare.create!(creative: @creative, user: reviewer, permission: :feedback, shared_by: @owner)
      subject = @topic.comments.create!(creative: @creative, user: @owner, content: "Draft")

      assert_no_difference -> { InboxAttention.count } do
        perform_enqueued_jobs(only: CommentNotificationJob) do
          @topic.comments.create!(creative: @creative, user: @owner, quoted_comment: subject,
            review_type: :question, content: "@Reviewer Bot: thoughts?", skip_dispatch: true)
        end
      end
    end

    test "tracking twice keeps one row and a failure does not raise" do
      source = approval_request
      attention = InboxAttention.find_by!(source_comment: source)

      again = InboxAttention.track!(inbox_comment: attention.inbox_comment, recipient: @owner, kind: "question")
      assert_equal attention, again
      assert_equal "approval", again.reload.kind
      assert_nil InboxAttention.track!(inbox_comment: nil, recipient: @owner, kind: "question")
      assert_nil InboxAttention.track!(inbox_comment: attention.inbox_comment, recipient: @owner, kind: nil)

      InboxAttention.stub(:create_or_find_by!, ->(*) { raise ActiveRecord::StatementInvalid, "boom" }) do
        assert_nil InboxAttention.track!(inbox_comment: attention.inbox_comment, recipient: @owner, kind: "review")
      end
    end

    test "deciding the approval resolves the attention with the decision" do
      approved = approval_request
      denied = approval_request(action: "approval_gate", mode: "async", task_id: 1, tool_call_id: "gate")

      approved.update!(action_executed_at: Time.current, action_executed_by: @owner)
      payload = denied.approval_gate_action.merge("decision" => { "decision" => "denied" })
      denied.update!(action: payload.to_json, action_executed_at: Time.current, action_executed_by: @owner)

      assert_equal %w[done approved], InboxAttention.find_by!(source_comment: approved).slice(:state, :resolved_via).values
      resolved = InboxAttention.find_by!(source_comment: denied)
      assert_equal "denied", resolved.resolved_via
      assert resolved.done?
      assert_not_nil resolved.resolved_at
      assert_equal 0, InboxAttention.waiting_count_for(@owner)
    end

    test "editing an undecided approval leaves the attention pending" do
      source = approval_request
      source.update!(content: "Publish the release notes now?")

      assert_equal "pending", InboxAttention.find_by!(source_comment: source).state
    end

    test "answering in the source topic resolves questions raised before the reply" do
      subject = @topic.comments.create!(creative: @creative, user: @owner, content: "Draft")
      question = mention(quoted_comment: subject, review_type: :question)
      elsewhere = @creative.topics.create!(name: "Other", user: @owner)

      elsewhere.comments.create!(creative: @creative, user: @owner, content: "Unrelated", skip_dispatch: true)
      @topic.comments.create!(creative: @creative, user: @agent, content: "Agent note", skip_dispatch: true)
      @topic.comments.create!(creative: @creative, user: @owner, content: "Note to self", private: true,
        skip_dispatch: true)
      attention = InboxAttention.find_by!(source_comment: question)
      assert_equal "pending", attention.reload.state

      @topic.comments.create!(creative: @creative, user: @owner, content: "Go with nine", skip_dispatch: true)
      assert_equal %w[done replied], attention.reload.slice(:state, :resolved_via).values
    end

    test "an inline inbox reply resolves the question it answers" do
      subject = @topic.comments.create!(creative: @creative, user: @owner, content: "Draft")
      question = mention(quoted_comment: subject, review_type: :question)
      attention = InboxAttention.find_by!(source_comment: question)
      reply = @inbox.comments.build(topic: @inbox.system_topic, user: @owner, content: "Nine", skip_dispatch: true)

      assert InboxReplyService.save(reply, alarm_id: attention.inbox_comment_id)
      assert_equal "replied", attention.reload.resolved_via
    end

    test "a failing auto-resolution never fails the message" do
      InboxAttention.stub(:resolve_for_reply, ->(*) { raise "boom" }) do
        assert @topic.comments.create!(creative: @creative, user: @owner, content: "Still saved", skip_dispatch: true)
      end
      source = approval_request
      InboxAttention.stub(:resolve_for_decision, ->(*) { raise "boom" }) do
        assert source.update!(action_executed_at: Time.current)
      end
    end

    test "a snooze hides the attention until it expires at read time" do
      attention = InboxAttention.find_by!(source_comment: approval_request)

      attention.snooze!(1.hour.from_now)
      assert_not attention.waiting?
      assert_equal [ attention ], InboxAttention.for_recipient(@owner).snoozed.to_a
      assert_empty InboxAttention.for_recipient(@owner).waiting

      travel 2.hours do
        assert attention.waiting?
        assert_equal [ attention ], InboxAttention.for_recipient(@owner).waiting.to_a
        assert_empty InboxAttention.for_recipient(@owner).snoozed
      end
    end

    test "resolve and reopen move between done and pending" do
      attention = InboxAttention.find_by!(source_comment: approval_request)
      attention.snooze!(1.hour.from_now)

      attention.resolve!(via: :manual)
      assert_equal [ attention ], InboxAttention.done.of_kind("approval").to_a
      assert_empty InboxAttention.done.of_kind("question")
      assert_equal 1, InboxAttention.of_kind(nil).count
      assert_nil attention.snoozed_until
      assert_empty InboxAttention.unresolved

      attention.reopen!
      assert attention.waiting?
      assert_nil attention.resolved_at
      assert_nil attention.resolved_via
    end

    test "every change rebroadcasts the recipient's attention badge" do
      streams = []
      Turbo::StreamsChannel.stub(:broadcast_replace_to, ->(stream, **options) { streams << [ stream, options ] }) do
        attention = InboxAttention.find_by!(source_comment: approval_request)
        attention.resolve!(via: :manual)
        attention.inbox_comment.destroy!
      end

      badges = streams.select { |_stream, options| options[:partial] == InboxAttention::Broadcasting::BADGE_PARTIAL }
      assert_equal [ [ "inbox", @owner ] ], badges.map(&:first).uniq
      assert_equal InboxAttention::Broadcasting::BADGE_TARGETS * 3, badges.map { |_stream, options| options[:target] }
      assert_equal [ 1, 1, 0, 0, 0, 0 ], badges.map { |_stream, options| options[:locals][:count] }
    end

    test "deleting a question refreshes the recipient's badges even when the notification survives" do
      draft = @topic.comments.create!(creative: @creative, user: @owner, content: "Draft")
      question = mention(quoted_comment: draft, review_type: :question)
      notice = InboxAttention.find_by!(source_comment: question).inbox_comment
      counts = []
      capture = lambda do |stream, **options|
        counts << options[:locals][:count] if stream == [ "inbox", @owner ] && options[:partial] == InboxAttention::Broadcasting::BADGE_PARTIAL
      end

      Turbo::StreamsChannel.stub(:broadcast_replace_to, capture) { question.destroy! }

      assert Comment.exists?(notice.id)
      assert_equal [ 0, 0 ], counts
    end

    test "a failing badge broadcast never fails the change" do
      attention = InboxAttention.find_by!(source_comment: approval_request)

      InboxAttention.stub(:broadcast_badge_to, ->(*) { raise "cable down" }) do
        assert attention.resolve!(via: :manual)
      end
    end

    test "the badge stream shows the count only when something waits" do
      empty = InboxAttention.badge_turbo_stream(@owner)
      assert_includes empty, "display:none"
      assert_includes empty, 'data-count="0"'

      approval_request
      waiting = InboxAttention.badge_turbo_stream(@owner)
      assert_includes waiting, 'target="mobile-inbox-attention-badge"'
      assert_includes waiting, "display:inline-flex"
      assert_includes waiting, 'data-count="1"'
    end

    test "snooze presets are the moments still ahead" do
      morning = Time.zone.local(2026, 12, 16, 10, 30)
      options = InboxAttention::SnoozePreset.options(morning)

      assert_equal %w[hour evening tomorrow next_week], options.keys
      assert_equal Time.zone.local(2026, 12, 16, 11, 30), options["hour"]
      assert_equal Time.zone.local(2026, 12, 16, 18, 0), options["evening"]
      assert_equal Time.zone.local(2026, 12, 17, 9, 0), options["tomorrow"]
      assert_equal Time.zone.local(2026, 12, 21, 9, 0), options["next_week"]

      night = Time.zone.local(2026, 12, 16, 19, 0)
      assert_equal %w[hour tomorrow next_week], InboxAttention::SnoozePreset.options(night).keys
      assert_nil InboxAttention::SnoozePreset.time_for("evening", night)
      assert_nil InboxAttention::SnoozePreset.time_for("bogus", morning)
      assert_equal options["tomorrow"], InboxAttention::SnoozePreset.time_for(:tomorrow, morning)
    end

    test "kind and state are restricted" do
      attention = InboxAttention.new(kind: "other", state: "open")

      assert_not attention.valid?
      assert attention.errors.key?(:kind)
      assert attention.errors.key?(:state)
    end

    test "an attention is removed with its notification or its source" do
      source = approval_request
      attention = InboxAttention.find_by!(source_comment: source)
      other = InboxAttention.find_by!(source_comment: approval_request)

      attention.inbox_comment.destroy!
      assert_not InboxAttention.exists?(attention.id)
      other.source_comment.destroy!
      assert_not InboxAttention.exists?(other.id)
    end

    test "a cancelled native gate is settled even for late delivery and skipped by backfill" do
      task = Task.create!(name: "Gate", agent: @agent, creative: @creative, topic_id: @topic.id,
        status: "pending_approval", pending_tool_call: { kind: "approval_gate", tool_call_id: "gate" })
      source = approval_request(action: "approval_gate", task_id: task.id, tool_call_id: "gate")
      attention = InboxAttention.find_by!(source_comment: source)
      assert attention.waiting?
      attention.snooze!(1.hour.from_now)
      task.update!(status: "cancelled")
      assert_equal "cancelled", attention.reload.resolved_via
      late = approval_request(action: "approval_gate", task_id: task.id, tool_call_id: "gate")
      assert_equal "cancelled", InboxAttention.find_by!(source_comment: late).resolved_via
      InboxAttention.delete_all
      assert_no_difference -> { InboxAttention.count } do
        InboxAttention.backfill_pending_approvals
      end
    end

    test "tracking a permission request reconciles a grant already in effect" do
      requester = users(:three)
      CreativeShare.create!(creative: @creative, user: requester, permission: :read, shared_by: @owner)
      notice = @inbox.comments.create!(topic: @inbox.system_topic, content: "Access requested", user: nil,
        skip_default_user: true)
      attention = InboxAttention.track!(inbox_comment: notice, recipient: @owner, kind: "review",
        source_creative: @creative, actor: requester, requested_permission: "read")
      assert_equal "granted", attention.reload.resolved_via
    end

    test "granting access resolves the permission request that asked for it" do
      requester = users(:three)
      notice = @inbox.comments.create!(topic: @inbox.system_topic, content: "Access requested", user: nil,
        skip_default_user: true)
      attention = InboxAttention.track!(inbox_comment: notice, recipient: @owner, kind: "review",
        source_creative: @creative, actor: requester, requested_permission: "read")

      @topic.comments.create!(creative: @creative, user: @owner, content: "Looking", skip_dispatch: true)
      CreativeShare.create!(creative: @creative, user: @agent, permission: :read, shared_by: @owner)
      assert_equal "pending", attention.reload.state

      CreativeShare.create!(creative: @creative, user: requester, permission: :read, shared_by: @owner)
      assert_equal %w[done granted], attention.reload.slice(:state, :resolved_via).values
    end

    test "a write request stays pending until write access is granted" do
      requester = users(:three)
      share = CreativeShare.create!(creative: @creative, user: requester, permission: :read, shared_by: @owner)
      notice = @inbox.comments.create!(topic: @inbox.system_topic, content: "Write requested", user: nil,
        skip_default_user: true)
      attention = InboxAttention.track!(inbox_comment: notice, recipient: @owner, kind: "review",
        source_creative: @creative, actor: requester, requested_permission: "write")

      share.update!(permission: :feedback)
      assert_equal "pending", attention.reload.state

      share.update!(permission: :admin)
      assert_equal "granted", attention.reload.resolved_via
    end

    test "a public grant settles a request unless the requester has a personal entry" do
      parent = Creative.create!(user: @owner, description: "Parent")
      @creative.update!(parent: parent)
      requester = users(:three)
      request = ->(text) do
        notice = @inbox.comments.create!(topic: @inbox.system_topic, content: text, user: nil, skip_default_user: true)
        InboxAttention.track!(inbox_comment: notice, recipient: @owner, kind: "review", source_creative: @creative,
          actor: requester, requested_permission: "read")
      end
      open_request = request.call("Access requested")

      CreativeShare.create!(creative: parent, user: nil, permission: :read, shared_by: @owner)
      assert_equal "granted", open_request.reload.resolved_via

      denied = CreativeShare.create!(creative: @creative, user: requester, permission: :no_access, shared_by: @owner)
      limited = request.call("Access requested again")
      CreativeShare.find_by!(creative: parent, user: nil).update!(permission: :feedback)
      assert_equal "pending", limited.reload.state

      denied.update!(permission: :read)
      assert_equal "granted", limited.reload.resolved_via
    end

    test "a grant above a closer, weaker share does not settle a write request" do
      parent = Creative.create!(user: @owner, description: "Parent")
      @creative.update!(parent: parent)
      requester = users(:three)
      closer = CreativeShare.create!(creative: @creative, user: requester, permission: :read, shared_by: @owner)
      notice = @inbox.comments.create!(topic: @inbox.system_topic, content: "Write requested", user: nil,
        skip_default_user: true)
      attention = InboxAttention.track!(inbox_comment: notice, recipient: @owner, kind: "review",
        source_creative: @creative, actor: requester, requested_permission: "write")

      CreativeShare.create!(creative: parent, user: requester, permission: :write, shared_by: @owner)
      assert_equal "pending", attention.reload.state

      closer.destroy!
      assert_equal "granted", attention.reload.resolved_via
    end

    test "an answer follows a question that moved to another topic" do
      subject = @topic.comments.create!(creative: @creative, user: @owner, content: "Draft")
      question = mention(quoted_comment: subject, review_type: :question)
      attention = InboxAttention.find_by!(source_comment: question)
      moved_to = @creative.topics.create!(name: "Elsewhere", user: @owner)
      question.update_columns(topic_id: moved_to.id)

      @topic.comments.create!(creative: @creative, user: @owner, content: "Unrelated here", skip_dispatch: true)
      assert_equal "pending", attention.reload.state

      moved_to.comments.create!(creative: @creative, user: @owner, content: "Nine", skip_dispatch: true)
      assert_equal "replied", attention.reload.resolved_via
    end

    test "an answer that arrived before the notification settles the attention at once" do
      subject = @topic.comments.create!(creative: @creative, user: @owner, content: "Draft")
      question = @topic.comments.create!(creative: @creative, user: @agent, quoted_comment: subject,
        review_type: :question, content: "@#{@owner.name}: nine or three?", skip_dispatch: true)
      @topic.comments.create!(creative: @creative, user: @owner, content: "Nine", skip_dispatch: true)

      perform_enqueued_jobs(only: CommentNotificationJob)

      assert_equal %w[done replied], InboxAttention.find_by!(source_comment: question).slice(:state, :resolved_via).values
    end

    test "a private note written before the notification leaves the attention pending" do
      subject = @topic.comments.create!(creative: @creative, user: @owner, content: "Draft")
      question = @topic.comments.create!(creative: @creative, user: @agent, quoted_comment: subject,
        review_type: :question, content: "@#{@owner.name}: nine or three?", skip_dispatch: true)
      @topic.comments.create!(creative: @creative, user: @owner, content: "Think", private: true, skip_dispatch: true)

      perform_enqueued_jobs(only: CommentNotificationJob)

      assert_equal "pending", InboxAttention.find_by!(source_comment: question).state
    end

    test "a decision that arrived before the notification settles the attention at once" do
      source = @topic.comments.create!(creative: @creative, user: @agent, approver: @owner, content: "Publish?",
        action: { action: "execute_tool", tool_name: "creative_update" }.to_json, skip_dispatch: true)
      source.update!(action_executed_at: Time.current, skip_notification_revision: true)

      perform_enqueued_jobs(only: CommentNotificationJob)

      assert_equal %w[done approved], InboxAttention.find_by!(source_comment: source).slice(:state, :resolved_via).values
    end

    test "a failing share resolution never fails the share" do
      InboxAttention.stub(:resolve_for_share, ->(*) { raise "boom" }) do
        assert CreativeShare.create!(creative: @creative, user: users(:three), permission: :read, shared_by: @owner)
      end
    end

    test "a handoff ignores messages between its trigger and notice even on delayed callbacks" do
      source = @topic.comments.create!(creative: @creative, user: @agent, content: "Start", skip_dispatch: true)
      earlier = @topic.comments.create!(creative: @creative, user: @owner, content: "Update", skip_dispatch: true)
      notice = @inbox.comments.create!(topic: @inbox.system_topic, content: "Take over", user: nil, skip_default_user: true)
      attention = InboxAttention.track!(inbox_comment: notice, recipient: @owner, kind: "handoff", source_comment: source)

      assert_equal "pending", attention.state
      InboxAttention.resolve_for_reply(earlier)
      assert_equal "pending", attention.reload.state
      @topic.comments.create!(creative: @creative, user: @owner, content: "On it", skip_dispatch: true)
      assert_equal "replied", attention.reload.resolved_via
      attention.reopen!
      attention.reconcile!
      assert_equal "replied", attention.reload.resolved_via
    end

    test "a handoff without a source comment resolves when the owner writes in its topic" do
      notice = @inbox.comments.create!(topic: @inbox.system_topic, content: "Stuck", user: nil, skip_default_user: true)
      attention = InboxAttention.track!(inbox_comment: notice, recipient: @owner, kind: "handoff",
        source_creative: @creative, source_topic: @topic, actor: @agent)

      @topic.comments.create!(creative: @creative, user: @owner, content: "Retry please", skip_dispatch: true)
      assert_equal "replied", attention.reload.resolved_via
    end

    test "a creative event handoff without a topic waits for a reply in Main" do
      notice = @inbox.comments.create!(topic: @inbox.system_topic, content: "Child added", user: nil, skip_default_user: true)
      attention = InboxAttention.track!(inbox_comment: notice, recipient: @owner, kind: "handoff",
        source_creative: @creative)

      assert_equal @creative.main_topic, attention.source_topic
      @topic.comments.create!(creative: @creative, user: @owner, content: "Other work", skip_dispatch: true)
      assert_equal "pending", attention.reload.state
      @creative.comments.create!(user: @owner, content: "Taking over", skip_dispatch: true)
      assert_equal "replied", attention.reload.resolved_via
    end

    test "backfill tracks undecided approval requests once" do
      pending_request = approval_request
      decided = approval_request
      decided.update!(action_executed_at: Time.current)
      unnotified = @topic.comments.create!(creative: @creative, user: @agent, approver: users(:three),
        content: "Other approver", action: { action: "execute_tool", tool_name: "x" }.to_json,
        skip_create_notifications: true, skip_dispatch: true)
      InboxAttention.delete_all

      assert_difference -> { InboxAttention.count }, 1 do
        2.times { InboxAttention.backfill_pending_approvals }
      end
      attention = InboxAttention.find_by!(source_comment: pending_request)
      assert_equal [ "approval", "pending", @owner.id ], attention.slice(:kind, :state, :recipient_id).values
      assert_not InboxAttention.exists?(source_comment: [ decided, unnotified ])
    end

    private

    def approval_request(payload = { action: "execute_tool", tool_name: "creative_update" })
      deliver do
        @topic.comments.create!(creative: @creative, user: @agent, approver: @owner,
          content: "Publish the release notes?", action: payload.to_json, skip_dispatch: true)
      end
    end

    def mention(attributes = {})
      deliver do
        @topic.comments.create!(creative: @creative, user: @agent, content: "@#{@owner.name}: please look",
          skip_dispatch: true, **attributes)
      end
    end

    def deliver(&block)
      comment = nil
      perform_enqueued_jobs(only: CommentNotificationJob) { comment = block.call }
      comment
    end
  end
end
