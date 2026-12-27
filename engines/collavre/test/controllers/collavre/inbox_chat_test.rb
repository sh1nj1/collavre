# frozen_string_literal: true

require "test_helper"

module Collavre
  class InboxChatTest < ActionDispatch::IntegrationTest
    setup do
      @user = users(:one)
      @other = users(:two)
      @inbox = @user.inbox_creative
      @record = Creative.create!(user: @user, description: "<b>Checkout policy</b>")
      sign_in_as(@user, password: "password")
    end

    test "suggestions prioritize the owner's live conversations and filter private messages" do
      topic = create_topic("Previous decision")
      add_message(topic, "Checkout once")
      add_message(topic, "Checkout secret", user: @other, private: true)
      add_message(create_topic("Hidden"), "Checkout confidential", user: @other, private: true)
      add_message(@inbox.main_topic, "Checkout Main")
      add_message(@inbox.system_topic, "Checkout System")
      create_topic("Checkout archive").archive!
      @other.inbox_creative.topics.create!(user: @other, name: "Checkout elsewhere")
      Creative.create!(description: "Checkout unrelated", user: @other)

      rows = suggestions("Checkout")
      assert_equal 2, rows.length
      assert_equal topic.id, rows.first["topic_id"]
      assert_equal "Checkout once", rows.first["excerpt"]
      assert_equal @record.id, rows.second["creative_id"]
      assert_equal "Checkout policy", rows.second["title"]
    end

    test "rank by keyword overlap with a hard cap, including topic titles without messages" do
      topic = create_topic("결제 재시도")
      4.times { |i| create_topic("결제 #{i}") }
      rows = suggestions("결제", "재시도")
      assert_equal 3, rows.size
      assert_equal topic.id, rows.first["topic_id"]
      assert_nil rows.first["excerpt"]
      assert_empty suggestions("%", "_", "a", nil, "!")
    end

    test "keyword suggestions consult the index without sending a draft to the semantic provider" do
      Search::SourceIndexer.creative(@record.id)
      Search::Hybrid.stub(:enabled?, true) do
        Search::SemanticProvider.stub(:rank, ->(*) { flunk "Draft sent to semantic search" }) do
          assert_equal @record.id, suggestions("Checkout").first["creative_id"]
          @record.update!(description: "Another title")
          assert_empty suggestions("Checkout")
        end
      end
    end

    test "the destination list and direct requests require write permission on an ordinary active original" do
      foreign = Creative.create!(description: "Checkout read only", user: @other)
      CreativeShare.create!(creative: foreign, user: @user, permission: :read, shared_by: @other)
      archived = Creative.create!(description: "Checkout archive", user: @user, archived_at: Time.current)
      slide = Creative.create!(description: '<div class="ppt-slide">Checkout slide</div>', user: @user)
      get collavre.inbox_conclusions_path, params: { search: "Checkout policy" }, as: :json
      assert_equal [ @record.id ], response.parsed_body.pluck("id")
      [ foreign, archived, @inbox, slide ].each do |row|
        get collavre.inbox_conclusion_path(row), as: :json
        assert_response :not_found
        apply(row, "x")
        assert_response :not_found
      end
    end

    test "an explicit destination search uses hybrid ranking when available" do
      Search::Hybrid.stub(:enabled?, true) do
        Search::Hybrid.stub(:new, ->(user:, scope:, query:) {
          assert_equal @user, user
          assert_equal "payment", query
          -> { scope.where(id: @record.id) }
        }) do
          get collavre.inbox_conclusions_path, params: { search: "payment" }, as: :json
          assert_equal [ @record.id ], response.parsed_body.pluck("id")
        end
      end
    end

    test "preview includes inherited readers and appending preserves formatting without moving messages" do
      child = Creative.create!(user: @user, parent: @record, description: "<b>Decision</b>")
      CreativeShare.create!(creative: @record, user: @other, permission: :read, shared_by: @user)
      data = preview(child)
      assert_equal "Decision", data["before"]
      assert_includes data["audience"], @other.name
      assert_includes data["audience"], @user.name
      assert_no_difference [ "Comment.count", "Creative.count" ] do
        apply(child, data["version"], "Only this <script>alert(1)</script>")
        assert_response :success
      end
      assert_includes child.reload.description, "<b>Decision</b>"
      assert_includes child.description, "&lt;script&gt;"
      apply(child, data["version"])
      assert_response :conflict
    end

    test "reject stale audience and invalid text and preserve the Markdown editor" do
      @record.update!(content_type_input: "markdown", markdown_source: "**Original**", markdown_editor: "rich")
      old = preview(@record)["version"]
      CreativeShare.create!(creative: @record, user: nil, permission: :read, shared_by: @user)
      apply(@record, old)
      assert_response :conflict
      current = preview(@record)
      assert_equal I18n.t("collavre.inbox_chat.public"), current["audience"]
      [ nil, "  ", "x" * 1201 ].each do |text|
        apply(@record, current["version"], text)
        assert_response :unprocessable_entity
      end
      apply(@record, current["version"])
      assert_response :success
      assert_equal "**Original**\n\nReviewed text", @record.reload.data["markdown_source"]
      assert_equal "rich", @record.data["editor"]
    end

    test "recheck permissions on apply even with the preview version" do
      foreign = Creative.create!(user: @other, description: "Shared")
      share = CreativeShare.create!(creative: foreign, user: @user, shared_by: @other, permission: :write)
      version = preview(foreign)["version"]
      share.update!(permission: :feedback)
      apply(foreign, version)
      assert_response :not_found
      assert_equal "Shared", foreign.reload.description
    end

    private

    def suggestions(*tokens)
      post collavre.inbox_suggestions_path, params: { search_tokens: tokens }, as: :json
      assert_response :success
      response.parsed_body
    end

    def create_topic(name)
      @inbox.topics.create!(user: @user, name: name)
    end

    def add_message(topic, content, user: @user, private: false)
      topic.comments.create!(creative: @inbox, user: user, content: content, private: private, skip_dispatch: true)
    end

    def preview(record)
      get collavre.inbox_conclusion_path(record), as: :json
      assert_response :success
      response.parsed_body
    end

    def apply(record, version, text = "Reviewed text")
      patch collavre.inbox_conclusion_path(record), params: { version: version, conclusion: text }, as: :json
    end
  end
end
