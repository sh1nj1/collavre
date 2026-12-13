# frozen_string_literal: true

require "test_helper"

class SubTopicsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @user.update!(email_verified_at: Time.current)
    @creative = Collavre::Creative.create!(description: "Plan", user: @user)
    @main = @creative.main_topic(fallback_user: @user)
    @comment = @creative.comments.create!(content: "1. First\n2. **Second**", user: @user, topic: @main,
                                          skip_dispatch: true)

    post session_path, params: { email: @user.email, password: "password" }
  end

  test "create starts a sub-topic and reopening returns the same one" do
    assert_difference "Collavre::Topic.count", 1 do
      post creative_sub_topics_path(@creative), params: { comment_id: @comment.id, quote: "Second" }, as: :json
    end
    assert_response :created
    json = JSON.parse(response.body)
    assert_equal "Second", json["name"]
    assert_equal @main.id, json["parent_topic_id"]
    assert_equal @comment.id, json["anchor_comment_id"]

    assert_no_difference "Collavre::Topic.count" do
      post creative_sub_topics_path(@creative), params: { comment_id: @comment.id, quote: "Second" }, as: :json
    end
    assert_response :ok
    assert_equal json["id"], JSON.parse(response.body)["id"]
  end

  test "create explains why a message cannot start a sub-topic" do
    post creative_sub_topics_path(@creative), params: { comment_id: @comment.id }, as: :json
    sub_topic = Collavre::Topic.find(JSON.parse(response.body)["id"])
    reply = @creative.comments.create!(content: "Reply", user: @user, topic: sub_topic, skip_dispatch: true)

    post creative_sub_topics_path(@creative), params: { comment_id: reply.id }, as: :json

    assert_response :unprocessable_entity
    assert_equal I18n.t("collavre.topics.sub_topic.not_startable"), JSON.parse(response.body)["error"]
  end

  test "create and show are refused without access to the creative" do
    stranger_creative = Collavre::Creative.create!(description: "Private", user: users(:two))
    comment = stranger_creative.comments.create!(content: "Secret", user: users(:two), skip_dispatch: true)
    sub_topic = Collavre::Topics::SubTopicStarter.new(creative: stranger_creative, user: users(:two), comment: comment).call.first

    assert_no_difference "Collavre::Topic.count" do
      post creative_sub_topics_path(stranger_creative), params: { comment_id: comment.id }, as: :json
    end
    assert_response :forbidden

    get creative_sub_topic_path(stranger_creative, sub_topic)
    assert_response :forbidden
  end

  test "show renders the pinned original with the selected passage" do
    sub_topic = start(quote: "Second")

    get creative_sub_topic_path(@creative, sub_topic)

    assert_response :success
    assert_select ".sub-topic-anchor[data-anchor-comment-id='#{@comment.id}'][data-anchor-quote='Second']"
    assert_select ".sub-topic-anchor-start[data-action='click->comments--topics#startSubTopicFromMessage']"
    assert_select ".sub-topic-anchor-back[data-topic-id='#{@main.id}'][data-comment-id='#{@comment.id}']"
    assert_select ".sub-topic-anchor-quote", text: "Second"
    assert_select ".sub-topic-anchor > .sub-topic-anchor-content", text: /1\. First/
  end

  test "show renders the whole message when nothing was selected" do
    get creative_sub_topic_path(@creative, start)

    assert_response :success
    assert_select ".sub-topic-anchor-quote", count: 0
    assert_select ".sub-topic-anchor > .sub-topic-anchor-content", text: /1\. First/
  end

  test "show says so when the original message is gone" do
    sub_topic = start
    @comment.destroy!

    get creative_sub_topic_path(@creative, sub_topic)

    assert_response :success
    assert_select ".sub-topic-anchor-missing", text: I18n.t("collavre.topics.sub_topic.original_missing")
  end

  test "show is empty for an ordinary topic" do
    get creative_sub_topic_path(@creative, @main)

    assert_response :no_content
  end

  test "the anchored message lists its sub-topics and only top-level messages offer to start one" do
    sub_topic = start(quote: "Second")
    @creative.comments.create!(content: "Reply", user: @user, topic: sub_topic, skip_dispatch: true)

    get creative_comments_path(@creative, topic_id: @main.id)
    assert_response :success
    assert_select "#comment_#{@comment.id} .comment-sub-topic-badge[data-topic-id='#{sub_topic.id}']" do
      assert_select ".comment-sub-topic-name", text: "Second"
      assert_select ".comment-sub-topic-count", text: "1"
    end
    assert_select "#comment_#{@comment.id} .sub-topic-comment-btn"

    get creative_comments_path(@creative, topic_id: sub_topic.id)
    assert_response :success
    assert_select ".sub-topic-comment-btn", count: 0
    assert_select ".comment-sub-topics", count: 0
  end

  test "an empty sub-topic shows the minimal prompt instead of onboarding cards" do
    get creative_comments_path(@creative, topic_id: start.id)

    assert_response :success
    assert_select ".feature-card-grid", count: 0
  end

  private

  def start(quote: nil)
    Collavre::Topics::SubTopicStarter.new(creative: @creative, user: @user, comment: @comment, quote: quote).call.first
  end
end
