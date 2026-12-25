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

  test "create is refused without access to the creative" do
    stranger_creative = Collavre::Creative.create!(description: "Private", user: users(:two))
    comment = stranger_creative.comments.create!(content: "Secret", user: users(:two), skip_dispatch: true)

    assert_no_difference "Collavre::Topic.count" do
      post creative_sub_topics_path(stranger_creative), params: { comment_id: comment.id }, as: :json
    end
    assert_response :forbidden
  end

  test "a sub-topic's chat leads with the original message by reference, then its own messages" do
    sub_topic = start(quote: "Second")
    reply = @creative.comments.create!(content: "Reply", user: @user, topic: sub_topic, skip_dispatch: true)

    get creative_comments_path(@creative, topic_id: sub_topic.id)

    assert_response :success
    assert_equal [ @comment.id, reply.id ], rendered_comment_ids
    assert_select "#comment_#{@comment.id}.sub-topic-reference[data-topic-id='#{@main.id}']" do
      assert_select ".comment-content", text: /1\. First/
      assert_select ".sub-topic-reference-source .comment-topic-switch" \
                    "[data-topic-id='#{@main.id}'][data-comment-id='#{@comment.id}']",
                    text: I18n.t("collavre.topics.sub_topic.reference_source", topic: @main.name)
    end
    assert_select "#comment_#{reply.id}.sub-topic-reference", count: 0
    # The referenced message is not the sub-topic's, so bulk actions cannot pick it.
    assert_select "#comment_#{@comment.id} .comment-select-checkbox", count: 0
    assert_select "#comment_#{reply.id} .comment-select-checkbox", count: 1
  end

  test "a sub-topic nobody has written in shows only the original message" do
    @comment.activity_logs.create!(activity: "LLM")
    get creative_comments_path(@creative, topic_id: start.id)

    assert_response :success
    assert_equal [ @comment.id ], rendered_comment_ids
    assert_select ".comment-item.sub-topic-reference", count: 1
    assert_select "turbo-frame#activity_log_details_#{@comment.id}[loading=lazy]", count: 1
  end

  test "the original message is not marked as a reference in its own topic" do
    start

    get creative_comments_path(@creative, topic_id: @main.id)

    assert_select "#comment_#{@comment.id}"
    assert_select ".sub-topic-reference", count: 0
    assert_select ".sub-topic-reference-source", count: 0
  end

  test "the reference comes with the page that holds the sub-topic's oldest message" do
    sub_topic = start
    replies = Array.new(Collavre::Comments::ListResponse::LIMIT + 2) do |index|
      @creative.comments.create!(content: "Reply #{index}", user: @user, topic: sub_topic, skip_dispatch: true)
    end

    get creative_comments_path(@creative, topic_id: sub_topic.id)
    assert_equal replies.last(Collavre::Comments::ListResponse::LIMIT).map(&:id), rendered_comment_ids

    get creative_comments_path(@creative, topic_id: sub_topic.id, before_id: replies[2].id)
    assert_equal [ @comment.id, replies[0].id, replies[1].id ], rendered_comment_ids
    assert_select ".comment-item.sub-topic-reference", count: 1

    get creative_comments_path(@creative, topic_id: sub_topic.id, before_id: replies[0].id)
    assert_empty rendered_comment_ids

    get creative_comments_path(@creative, topic_id: sub_topic.id, after_id: replies[-2].id)
    assert_equal [ replies.last.id ], rendered_comment_ids
  end

  test "a chat with a source pane gets the reference with every list it loads, never with a page" do
    sub_topic = start(quote: "Second")
    replies = Array.new(Collavre::Comments::ListResponse::LIMIT + 2) do |index|
      @creative.comments.create!(content: "Reply #{index}", user: @user, topic: sub_topic, skip_dispatch: true)
    end

    # The newest page does not hold the oldest message, and still leads with the reference.
    get creative_comments_path(@creative, topic_id: sub_topic.id, source_pane: 1)
    assert_equal [ @comment.id, *replies.last(Collavre::Comments::ListResponse::LIMIT).map(&:id) ], rendered_comment_ids
    assert_select "#comment_#{@comment.id}.sub-topic-reference[data-sub-topic-quote='Second']"
    assert_select "#comment_#{replies.last.id}[data-sub-topic-quote]", count: 0

    get creative_comments_path(@creative, topic_id: sub_topic.id, source_pane: 1, around_comment_id: replies[5].id)
    assert_equal @comment.id, rendered_comment_ids.first

    # The pane already holds it when older or newer messages are paged in.
    get creative_comments_path(@creative, topic_id: sub_topic.id, source_pane: 1, before_id: replies[2].id)
    assert_equal [ replies[0].id, replies[1].id ], rendered_comment_ids
    get creative_comments_path(@creative, topic_id: sub_topic.id, source_pane: 1, after_id: replies[-2].id)
    assert_equal [ replies.last.id ], rendered_comment_ids
  end

  test "the source pane keeps the reference while searching, beside the matches or their absence" do
    sub_topic = start
    reply = @creative.comments.create!(content: "Needle", user: @user, topic: sub_topic, skip_dispatch: true)

    get creative_comments_path(@creative, topic_id: sub_topic.id, source_pane: 1, search: "needle")
    assert_equal [ @comment.id, reply.id ], rendered_comment_ids
    # A sub-topic about the whole message has no passage to point at.
    assert_select "#comment_#{@comment.id}.sub-topic-reference[data-sub-topic-quote]", count: 0

    get creative_comments_path(@creative, topic_id: sub_topic.id, source_pane: 1, search: "nothing like it")
    assert_equal [ @comment.id ], rendered_comment_ids
    assert_select "#no-search-results"
  end

  test "an empty sub-topic shows its empty state beside the reference" do
    get creative_comments_path(@creative, topic_id: start.id, source_pane: 1)

    assert_equal [ @comment.id ], rendered_comment_ids
    assert_select "#no-comments"
  end

  test "the source pane is not offered a reference outside a sub-topic" do
    start

    get creative_comments_path(@creative, topic_id: @main.id, source_pane: 1)
    assert_select ".sub-topic-reference", count: 0

    get creative_comments_path(@creative, source_pane: 1)
    assert_select ".sub-topic-reference", count: 0
  end

  test "the topic list describes each sub-topic by its passage and message count" do
    sub_topic = start(quote: "Second")
    whole = start
    @creative.comments.create!(content: "Reply", user: @user, topic: sub_topic, skip_dispatch: true)
    @creative.comments.create!(content: "Private", user: @user, topic: sub_topic, private: true, skip_dispatch: true)

    get creative_topics_path(@creative), as: :json

    topics = JSON.parse(response.body)["topics"].index_by { |topic| topic["id"] }
    assert_equal({ "anchor_comment_id" => @comment.id, "anchor_quote" => "Second", "message_count" => 1 },
                 topics[sub_topic.id].slice("anchor_comment_id", "anchor_quote", "message_count"))
    assert_equal({ "anchor_comment_id" => @comment.id, "anchor_quote" => nil, "message_count" => 0 },
                 topics[whole.id].slice("anchor_comment_id", "anchor_quote", "message_count"))
    assert_empty topics[@main.id].slice("anchor_comment_id", "anchor_quote", "message_count")
  end

  test "a search inside a sub-topic lists only its matches" do
    sub_topic = start
    reply = @creative.comments.create!(content: "Needle", user: @user, topic: sub_topic, skip_dispatch: true)

    get creative_comments_path(@creative, topic_id: sub_topic.id, search: "needle")

    assert_equal [ reply.id ], rendered_comment_ids
  end

  test "private messages do not offer a shared sub-topic" do
    @comment.update!(private: true)
    get creative_comments_path(@creative, topic_id: @main.id)
    assert_response :success
    assert_select "#comment_#{@comment.id}[data-sub-topic-startable='false']" do
      assert_select ".sub-topic-comment-btn", count: 0
    end
  end

  test "the anchored message lists its sub-topics and only messages outside a sub-topic can start one" do
    sub_topic = start(quote: "Second")
    reply = @creative.comments.create!(content: "Reply", user: @user, topic: sub_topic, skip_dispatch: true)

    @creative.comments.create!(content: "Private reply", user: @user, topic: sub_topic, private: true,
                               skip_dispatch: true)

    get creative_comments_path(@creative, topic_id: @main.id)
    assert_response :success
    assert_select "#comment_#{@comment.id}[data-sub-topic-startable='true']" do
      %w[convert-comment-btn edit-comment-btn sub-topic-comment-btn copy-comment-link-btn].each do |action|
        assert_select ".comment-action-container > button.#{action}.comment-action-btn", count: 1
      end
      assert_select "button.sub-topic-comment-btn[data-action='click->comment#startSubTopic']", text: I18n.t("collavre.topics.sub_topic.start_button")
      assert_select ".comment-sub-topic-badge[data-topic-id='#{sub_topic.id}']" do
        assert_select ".comment-sub-topic-name", text: "Second"
        assert_select ".comment-sub-topic-count", text: "1"
      end
    end

    get creative_comments_path(@creative, topic_id: sub_topic.id)
    assert_response :success
    assert_select "#comment_#{reply.id} .sub-topic-comment-btn", count: 0
    assert_select "#comment_#{reply.id}[data-sub-topic-startable='false'] .comment-sub-topics", count: 0
    # The reference is the original itself, so another passage of it can start a sibling sub-topic.
    assert_select "#comment_#{@comment.id}[data-sub-topic-startable='true']"
  end

  test "the chat popup hands the selection menu its sub-topic and new-topic labels" do
    get creatives_path(id: @creative.id)

    assert_response :success
    assert_select "#comments-popup[data-sub-topic-button-text='#{I18n.t('collavre.topics.sub_topic.start_button')}']" \
                  "[data-new-topic-button-text='#{I18n.t('collavre.topics.quote_topic.button')}']"
  end

  test "the chat popup has the sub-topic breadcrumb, list labels and the pane beside its messages" do
    get creatives_path(id: @creative.id)

    assert_response :success
    assert_select "#comments-popup[data-sub-topic-back-text='#{I18n.t('collavre.topics.sub_topic.back_to_parent', topic: '%{topic}')}']" \
                  "[data-sub-topic-search-placeholder-text='#{I18n.t('collavre.topics.sub_topic.search_placeholder')}']" \
                  "[data-sub-topic-message-count-text='#{I18n.t('collavre.topics.sub_topic.message_count', count: '%{count}')}']" \
                  "[data-sub-topic-archive-text='#{I18n.t('collavre.topics.sub_topic.archive')}']" \
                  "[data-sub-topic-delete-text='#{I18n.t('collavre.topics.sub_topic.delete')}']" do
      assert_select ".sub-topic-crumb[hidden][data-comments--topics-target='subTopicCrumb']"
      # The lightbox listens on the pair, so images open from the pane as well.
      assert_select ".comments-split[data-comments--list-target='split']" \
                    "[data-controller='comment-image-lightbox'][data-action='click->comment-image-lightbox#open']" do
        assert_select ".sub-topic-source[hidden][data-comments--list-target='sourcePane']"
        assert_select "#comments-list"
      end
    end
  end

  private

  def rendered_comment_ids
    css_select(".comment-item").map { |node| node["data-comment-id"].to_i }
  end

  def start(quote: nil)
    Collavre::Topics::SubTopicStarter.new(creative: @creative, user: @user, comment: @comment, quote: quote).call.first
  end
end
