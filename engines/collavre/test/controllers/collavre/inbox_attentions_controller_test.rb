# frozen_string_literal: true

require "test_helper"
require_relative "../../support/comment_action_reads"

module Collavre
  class InboxAttentionsControllerTest < ActionDispatch::IntegrationTest
    include CommentActionReads

    setup do
      @owner = users(:one)
      @agent = users(:two)
      @agent.update!(llm_vendor: "openai")
      @creative = Creative.create!(user: @owner, description: "Release planning")
      @topic = @creative.topics.create!(name: "Work", user: @owner)
      @inbox = Creative.inbox_for(@owner)
      sign_in_as(@owner, password: "password")
    end

    test_both_reads "index reads approval actions in bulk" do
      3.times { track("approval", source: approval_source) }

      assert_queries_match(/FROM "comment_actions"/, count: CommentAction.read_enabled? ? 1 : 0) do
        get collavre.inbox_attentions_path
      end
      assert_select "button.approve-comment-btn", 3
    end

    test "topic payload counts only waiting items in the owner inbox" do
      track("question")
      track("review").resolve!(via: :manual)
      get collavre.creative_topics_url(@inbox), as: :json
      assert_equal 1, response.parsed_body.fetch("attention_count")
      get collavre.creative_topics_url(@creative), as: :json
      assert_equal 0, response.parsed_body.fetch("attention_count")
    end

    test "index lists waiting items oldest first with the waiting count" do
      approval = track("approval", source: approval_source)
      question = track("question", source: quoting_source)
      approval.update_columns(created_at: 2.days.ago)
      track("review").resolve!(via: :manual)

      get collavre.inbox_attentions_path

      assert_response :success
      assert_select "turbo-frame#inbox-attention-list > [data-attention-count='2']"
      assert_operator response.body.index(dom_id(approval)), :<, response.body.index(dom_id(question))
      assert_select "##{dom_id(approval)} .pending-label", I18n.t("collavre.comments.pending_label")
      assert_select "##{dom_id(approval)} .attention-age", 0
      assert_select "##{dom_id(question)} .attention-age"
      assert_select "##{dom_id(approval)} .attention-quote", "Publish?"
      assert_select "##{dom_id(question)} .attention-quote", 0
      assert_select "##{dom_id(approval)} button.approve-comment-btn[data-attention-action=decide]" \
        "[data-url='#{collavre.approve_creative_comment_path(@creative, approval.source_comment)}']"
      assert_select "##{dom_id(approval)} button.deny-comment-btn", 0
      assert_select "##{dom_id(approval)} [data-url='#{collavre.resolve_inbox_attention_path(approval)}']", 0
      assert_select "##{dom_id(approval)} .inbox-chat-links a", I18n.t("collavre.comments.inbox_view_original")
      notice = question.inbox_comment
      assert_select "##{dom_id(question)} [data-attention-action=reply]" \
        "[data-alarm-id='#{notice.id}'][data-topic-id='#{notice.topic_id}']"
      assert_select "##{dom_id(question)} [data-url='#{collavre.resolve_inbox_attention_path(question)}']"
      assert_select ".attention-done", 0
    end

    test "pending sort uses creation time and breaks ties by id" do
      first = track("question")
      second = track("question")
      older = track("question")
      second.update_columns(created_at: first.created_at)
      older.update_columns(created_at: 1.day.ago)

      get collavre.inbox_attentions_path(sort: "newest")
      assert_equal [ second, first, older ].map { |item| dom_id(item) }, css_select(".attention-item").pluck("id")

      get collavre.inbox_attentions_path(sort: "unknown")
      assert_equal [ older, first, second ].map { |item| dom_id(item) }, css_select(".attention-item").pluck("id")
    end

    test "stored notifications remain but inaccessible approval text and actions are hidden" do
      hidden = approval_source(approver: users(:three))
      hidden.update_columns(private: true, content: "Private update")
      track("approval", source: hidden)
      @creative = Creative.create!(user: @agent, description: "Unshared")
      @topic = @creative.topics.create!(name: "Other", user: @agent)
      source = approval_source
      track("approval", source: source)
      source.update_columns(content: "Later edit")

      get collavre.inbox_attentions_path
      assert_select ".attention-item .comment-content", text: "Notice approval", count: 2
      assert_select ".attention-quote, [data-attention-action=decide]", 0
      assert_no_match(/Later edit|Private update/, response.body)
    end

    test "an approval gate offers deny, and a foreign approval offers no decision" do
      gate = track("approval", source: approval_source(action: "approval_gate", mode: "async", task_id: 1, tool_call_id: "gate"))
      foreign = track("approval", source: approval_source(approver: users(:three)))

      get collavre.inbox_attentions_path(kind: "approval")

      assert_select "##{dom_id(gate)} button.deny-comment-btn" \
        "[data-url='#{collavre.deny_creative_comment_path(@creative, gate.source_comment)}']"
      assert_select "##{dom_id(gate)} button.cancel-comment-btn[data-url='#{collavre.cancel_creative_comment_path(@creative, gate.source_comment)}']"
      assert_select "##{dom_id(gate)} textarea[data-approval-reason]"
      assert_select "##{dom_id(foreign)} textarea", 0
      assert_select "##{dom_id(gate)} button.approve-comment-btn"
      assert_select "##{dom_id(foreign)} button.approve-comment-btn, ##{dom_id(foreign)} button.deny-comment-btn", 0
    end

    test "cancel clears a stale async approval from the inbox without scheduling recovery" do
      source = approval_source(action: "approval_gate", mode: "async", task_id: -1)
      gate = track("approval", source: source)
      post collavre.cancel_creative_comment_path(@creative, source)
      assert_response :success
      assert_equal "cancelled", gate.reload.resolved_via
      refute source.reload.async_approval_recovery_pending?
      assert_nil source.approval_gate_action["decision"]
      get collavre.inbox_attentions_path(kind: "approval")
      assert_select "##{dom_id(gate)}", 0
    end

    test "handoff chat links target the recorded topic when available" do
      handoff = track("handoff", creative: @creative)
      handoff.update!(source_topic: @topic)
      untargeted = track("review", creative: @creative)

      get collavre.inbox_attentions_path

      targeted_path = collavre.creative_path(@creative, open_comments: true, topic_id: @topic.id)
      fallback_path = collavre.creative_path(@creative, open_comments: true)
      assert_select "##{dom_id(handoff)} .inbox-chat-links a[href='#{targeted_path}']"
      assert_select "##{dom_id(untargeted)} .inbox-chat-links a[href='#{fallback_path}']"
    end

    test "index filters by kind and state and falls back on unknown values" do
      question = track("question", source: quoting_source)
      handoff = track("handoff", creative: @creative)
      bare = track("handoff")
      done = track("review")
      done.resolve!(via: :granted)
      manual = track("question")
      manual.resolve!(via: :manual)

      get collavre.inbox_attentions_path(kind: "handoff", state: "bogus")
      assert_select ".attention-item", 2
      assert_select "##{dom_id(handoff)} .inbox-chat-links a", I18n.t("collavre.comments.inbox_view_chat")
      assert_select "##{dom_id(handoff)} [data-attention-action=reply]", 0
      assert_select "##{dom_id(bare)} .inbox-chat-links", 0
      assert_select "##{dom_id(question)}", 0

      get collavre.inbox_attentions_path(kind: "bogus", state: "done")
      assert_select ".attention-item", 2
      assert_select "##{dom_id(done)} .attention-outcome", /#{I18n.t('collavre.inbox_attention.outcome.granted')}/
      assert_select "##{dom_id(done)} button", 0
      assert_select "##{dom_id(manual)} [data-url='#{collavre.reopen_inbox_attention_path(manual)}']"
      assert_select "##{dom_id(done)} .attention-age", 0
      assert_operator response.body.index(dom_id(manual)), :<, response.body.index(dom_id(done))
    end

    test "a cancelled gate shows its outcome without decision or reopen buttons" do
      gate = track("approval", source: approval_source(action: "approval_gate", task_id: -1, tool_call_id: "closed"))
      get collavre.inbox_attentions_path(state: "done")
      assert_select "##{dom_id(gate)} .attention-outcome", /#{I18n.t('collavre.inbox_attention.outcome.cancelled')}/
      assert_select "##{dom_id(gate)} button", 0
    end

    test "empty states name the state or the filter" do
      get collavre.inbox_attentions_path
      assert_select ".attention-empty.attention-all-clear[role='status']" do
        assert_select "svg.attention-all-clear-icon[aria-hidden='true']"
        assert_select ".attention-all-clear-title", I18n.t("collavre.inbox_attention.empty.pending")
        assert_select ".attention-all-clear-hint", I18n.t("collavre.inbox_attention.empty.pending_hint")
      end

      get collavre.inbox_attentions_path(kind: "review")
      assert_select ".attention-all-clear", 0
      assert_select ".attention-empty", I18n.t("collavre.inbox_attention.empty.filtered")

      get collavre.inbox_attentions_path(state: "snoozed")
      assert_select ".attention-all-clear", 0
      assert_select ".attention-empty", I18n.t("collavre.inbox_attention.empty.snoozed")

      get collavre.inbox_attentions_path(state: "done", kind: "review")
      assert_select ".attention-empty", I18n.t("collavre.inbox_attention.empty.filtered")
    end

    test "snoozed lists what is set aside, soonest first" do
      later = track("question")
      later.snooze!(2.days.from_now)
      sooner = track("review")
      sooner.snooze!(1.hour.from_now)
      track("handoff").snooze!(1.minute.ago)

      get collavre.inbox_attentions_path(state: "snoozed")

      assert_select ".attention-item", 2
      assert_operator response.body.index(dom_id(sooner)), :<, response.body.index(dom_id(later))
      assert_select "turbo-frame [data-attention-count='1']"

      get collavre.count_inbox_attentions_path
      assert_equal({ "count" => 1 }, response.parsed_body)
    end

    test "snooze sets the item aside until the chosen moment" do
      attention = track("question")

      travel_to Time.zone.local(2026, 12, 16, 10, 0) do
        get collavre.inbox_attentions_path
        assert_select "##{dom_id(attention)} .attention-snooze-menu button", 4
        base = collavre.snooze_inbox_attention_path(attention)
        assert_select "##{dom_id(attention)} .attention-snooze-menu button[data-url^='#{base}']" \
          "[data-url$='preset=tomorrow'] span", "12-17 09:00"
        assert_select "##{dom_id(attention)} .attention-snooze-menu button[data-url$='preset=hour'] span", "11:00"

        patch collavre.snooze_inbox_attention_path(attention, preset: "tomorrow")
        assert_response :no_content
        assert_equal [ "snoozed", Time.zone.local(2026, 12, 17, 9, 0) ], attention.reload.slice(:state, :snoozed_until).values

        get collavre.inbox_attentions_path(state: "snoozed")
        assert_select "##{dom_id(attention)} .attention-outcome", /2026-12-17 09:00/
        assert_select "##{dom_id(attention)} .attention-snooze", 0
        assert_select "##{dom_id(attention)} [data-url='#{collavre.reopen_inbox_attention_path(attention)}']",
          I18n.t("collavre.inbox_attention.snooze.wake")
      end
    end

    test "snooze refuses an unknown moment and a settled item" do
      attention = track("question")
      patch collavre.snooze_inbox_attention_path(attention, preset: "someday")
      assert_response :unprocessable_entity
      assert_equal "pending", attention.reload.state

      attention.resolve!(via: :manual)
      patch collavre.snooze_inbox_attention_path(attention, preset: "hour")
      assert_response :unprocessable_entity
      assert_equal "done", attention.reload.state
    end

    test "the navigation shows the attention badge beside the unread badge" do
      track("question")

      get collavre.creatives_path
      assert_select "#inbox-menu-btn #desktop-inbox-attention-badge.badge-attention[data-count='1']", "1"
      assert_select "#mobile-inbox-attention-badge[data-count='1']"
      assert_select "#inbox-menu-btn #desktop-inbox-badge"
    end

    test "resolve and reopen change the state" do
      attention = track("question")

      patch collavre.resolve_inbox_attention_path(attention)
      assert_response :no_content
      assert_equal %w[done manual], attention.reload.slice(:state, :resolved_via).values

      attention.update!(resolved_via: "replied")
      patch collavre.resolve_inbox_attention_path(attention)
      assert_equal "replied", attention.reload.resolved_via

      patch collavre.reopen_inbox_attention_path(attention)
      assert_response :no_content
      assert_equal "pending", attention.reload.state
    end

    test "a reply from the chat composer answers in the source topic and settles the attention" do
      attention = track("question", source: quoting_source)
      track("review", source: quoting_source)
      notice = attention.inbox_comment

      assert_difference -> { @topic.comments.where(user: @owner).count }, 1 do
        post collavre.creative_comments_path(@inbox), params: {
          comment: { content: "Go with nine", topic_id: notice.topic_id }, inbox_alarm_id: notice.id
        }
      end

      assert_response :created
      assert_equal "Go with nine", @topic.comments.order(:id).last.content
      assert_equal %w[done replied], attention.reload.slice(:state, :resolved_via).values

      get collavre.inbox_attentions_path(state: "all")
      assert_select ".inbox-notice .inbox-reply-sent", text: /#{I18n.t("collavre.comments.inbox_reply_sent")}/
      assert_select ".inbox-notice .inbox-chat-links a[href*='comment_id=#{@topic.comments.order(:id).last.id}']"
      assert_select ".inbox-notice .inbox-reply-comment-btn[data-attention-action=reply]"
    end

    test "another user's attention is not reachable" do
      attention = track("question")
      sign_in_as(users(:three), password: "password")

      get collavre.inbox_attentions_path
      assert_select ".attention-item", 0
      patch collavre.resolve_inbox_attention_path(attention)
      assert_response :not_found
      assert_equal "pending", attention.reload.state
    end

    test "attention topic is reserved, unique and separate from the ordinary topic chips" do
      @inbox.topics.create!(user: @owner, name: "__collavre_attention__")
      get collavre.creative_topics_url(@inbox), as: :json
      id = response.parsed_body.fetch("attention_topic_id")
      assert_equal id, @inbox.attention_topic.id
      assert @inbox.attention_topic.read_only_feed?
      assert_not_equal "__collavre_attention__", @inbox.attention_topic.name
      get collavre.creative_topics_url(@inbox), as: :json
      assert_not_includes response.parsed_body.fetch("topics").pluck("id"), id
      assert_raises(ArgumentError) { @creative.attention_topic }
      post collavre.creative_comments_path(@inbox), params: { comment: { content: "No", topic_id: id } }
      assert_response :forbidden
      delete collavre.creative_topic_path(@inbox, id)
      assert_response :unprocessable_entity
    end

    test "the comments endpoint pages the owner's visible notices across equal timestamps" do
      topic = @inbox.attention_topic
      items = Array.new(21) { track("question") }
      track("review")
      hidden = track("question")
      hidden.inbox_comment.update_columns(private: true)
      path = collavre.creative_comments_path(@inbox)
      params = { topic_id: topic.id, kind: "question" }
      [ [ "pending", "oldest" ], [ "pending", "newest" ], [ "snoozed", "oldest" ], [ "done", "oldest" ] ].each do |state, sort|
        InboxAttention.where(id: items).update_all(state: state, created_at: 1.day.ago,
          snoozed_until: 1.day.from_now, resolved_at: Time.current)
        get path, params: params.merge(state: state, sort: sort)
        assert_response :success
        assert_select "[data-attention-count]", 0
        assert_equal topic.id.to_s, response.headers["X-Topic-Id"]
        expected = state == "done" || sort == "newest" ? items.reverse : items
        assert_equal expected.first(20).map { |item| dom_id(item) }, css_select(".attention-item").pluck("id")
        get css_select("turbo-frame[loading=lazy]").first["src"]
        assert_select "[data-attention-count]", 0
        assert_equal [ dom_id(expected.last) ], css_select(".attention-item").pluck("id")
        assert_select "turbo-frame[loading=lazy]", 0
      end
      get path, params: params.merge(cursor: "bad")
      assert_select ".attention-item", 0
      CreativeShare.create!(creative: @inbox, user: @agent, permission: :read, shared_by: @owner)
      sign_in_as(@agent, password: "password")
      get path, params: params
      assert_response :forbidden
    end

    test "completed approvals show the decision once in the byline" do
      %w[approved denied].each do |status|
        item = track("approval", source: approval_source)
        item.resolve!(via: status)
        get collavre.inbox_attentions_path(state: "done")
        assert_select "##{dom_id(item)}" do
          assert_select ".comment-byline .#{status}-label", I18n.t("collavre.comments.#{status}_label")
          assert_select ".attention-label, .pending-label, textarea, button", 0
          assert_select ".attention-outcome", I18n.l(item.resolved_at.in_time_zone, format: :chat_timestamp)
        end
      end
    end

    test "visible notices are read individually in the current inbox only" do
      request = track("question")
      older, latest = 2.times.map do |i|
        @inbox.comments.create!(topic: @inbox.system_topic, content: "News #{i}", skip_default_user: true)
      end
      other = approval_source
      2.times do
        post collavre.read_visible_inbox_attentions_path, params: {
          comment_ids: [ latest.id, request.inbox_comment_id, other.id ]
        }, as: :json
        assert_equal 1, response.parsed_body.fetch("remaining")
      end
      assert_equal [ latest.id ], InboxNoticeRead.where(user_id: @owner.id).pluck(:comment_id)
      get collavre.inbox_attentions_path(state: "all")
      assert_select "#notice-#{latest.id}.unread", 0
      assert_select "#notice-#{older.id}.unread", 1
      assert_select ".notice-heading [data-attention-action=delete][hidden]"
      assert_select ".notice-heading [data-attention-action=read]"
      assert request.reload.waiting?
    end

    test "all shows requests once followed by paged ordinary notices without reading other topics" do
      request = track("question")
      track("review").resolve!(via: :manual)
      track("handoff").snooze!(1.hour.from_now)
      rows = 21.times.map do |i|
        @inbox.comments.create!(topic: @inbox.system_topic, content: "News #{i}", skip_default_user: true)
      end
      get collavre.inbox_attentions_path(state: "all")
      assert_select ".attention-item", 1
      assert_select ".inbox-notice.unread", 20
      assert_operator response.body.index(dom_id(request)), :<, response.body.index("notice-#{rows.last.id}")
      assert_equal "notice-#{rows.last.id}", css_select(".inbox-notice").first["id"]
      get css_select("turbo-frame[loading=lazy]").first["src"]
      assert_select ".inbox-notice", 1
      assert_select "#notice-#{rows.first.id}"
      assert_equal 21, Comments::InboxNoticesPage.new(@inbox, @owner).unread_count
      post "/comment_read_pointers/update", params: { creative_id: @inbox.id,
        topic_watermarks: { @inbox.system_topic.id => rows.last.id } }, as: :json
      assert_response :success
      assert_equal 0, Comments::InboxNoticesPage.new(@inbox, @owner).unread_count
      assert request.reload.waiting?
      get collavre.inbox_attentions_path(state: "all", kind: "question")
      assert_select ".inbox-notice", 0
    end

    private

    def dom_id(record)
      ActionView::RecordIdentifier.dom_id(record)
    end

    def approval_source(approver: @owner, **payload)
      payload = { action: "execute_tool", tool_name: "creative_update" } if payload.empty?
      @topic.comments.create!(creative: @creative, user: @agent, approver: approver, content: "Publish?",
        action: payload.to_json, skip_dispatch: true, skip_create_notifications: true)
    end

    def quoting_source
      subject = @topic.comments.create!(creative: @creative, user: @owner, content: "Draft", skip_dispatch: true)
      @topic.comments.create!(creative: @creative, user: @agent, quoted_comment: subject, review_type: :question,
        content: "@#{@owner.name}: nine or three?", skip_dispatch: true, skip_create_notifications: true)
    end

    def track(kind, source: nil, creative: nil)
      notice = @inbox.comments.create!(topic: @inbox.system_topic, content: "Notice #{kind}", user: nil,
        skip_default_user: true, quoted_comment: source)
      InboxAttention.track!(inbox_comment: notice, recipient: @owner, kind: kind, source_comment: source,
        source_creative: creative)
    end
  end
end
