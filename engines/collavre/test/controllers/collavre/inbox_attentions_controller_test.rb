# frozen_string_literal: true

require "test_helper"

module Collavre
  class InboxAttentionsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @owner = users(:one)
      @agent = users(:two)
      @agent.update!(llm_vendor: "openai")
      @creative = Creative.create!(user: @owner, description: "Release planning")
      @topic = @creative.topics.create!(name: "Work", user: @owner)
      @inbox = Creative.inbox_for(@owner)
      sign_in_as(@owner, password: "password")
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
      assert_select "##{dom_id(approval)} .attention-label", I18n.t("collavre.inbox_attention.kind.approval")
      assert_select "##{dom_id(approval)} .attention-age"
      assert_select "##{dom_id(approval)} .attention-quote", "Publish?"
      assert_select "##{dom_id(question)} .attention-quote", 0
      assert_select "##{dom_id(approval)} button.approve-comment-btn[data-attention-action=decide]" \
        "[data-url='#{collavre.approve_creative_comment_path(@creative, approval.source_comment)}']"
      assert_select "##{dom_id(approval)} button.deny-comment-btn", 0
      assert_select "##{dom_id(approval)} [data-url='#{collavre.resolve_inbox_attention_path(approval)}']", 0
      assert_select "##{dom_id(approval)} .inbox-chat-links a", I18n.t("collavre.comments.inbox_view_original")
      assert_select "##{dom_id(question)} [data-attention-action=reply]" \
        "[data-url='#{collavre.reply_inbox_attention_path(question)}']"
      assert_select "##{dom_id(question)} [data-url='#{collavre.resolve_inbox_attention_path(question)}']"
      assert_select ".attention-done", 0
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
      assert_select "##{dom_id(gate)} button.approve-comment-btn"
      assert_select "##{dom_id(foreign)} button.approve-comment-btn, ##{dom_id(foreign)} button.deny-comment-btn", 0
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
      assert_select ".attention-empty", I18n.t("collavre.inbox_attention.empty.pending")

      get collavre.inbox_attentions_path(state: "snoozed")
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

    test "reply answers in the source topic and settles the attention" do
      source = quoting_source
      attention = track("question", source: source)

      assert_difference -> { @topic.comments.where(user: @owner).count }, 1 do
        post collavre.reply_inbox_attention_path(attention), params: { content: " Go with nine " }
      end

      assert_response :no_content
      assert_equal "Go with nine", @topic.comments.order(:id).last.content
      assert_equal %w[done replied], attention.reload.slice(:state, :resolved_via).values
    end

    test "reply reports a blank answer and an undeliverable one" do
      attention = track("question", source: quoting_source)
      post collavre.reply_inbox_attention_path(attention), params: { content: " " }
      assert_response :unprocessable_entity
      assert response.parsed_body["error"].present?

      unquoted = track("handoff")
      post collavre.reply_inbox_attention_path(unquoted), params: { content: "Hello" }
      assert_response :conflict
      assert_equal I18n.t("collavre.comments.inbox_reply_failed"), response.parsed_body["error"]
      assert_equal "pending", unquoted.reload.state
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
