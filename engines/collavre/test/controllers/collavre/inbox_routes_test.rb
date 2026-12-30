require "test_helper"

module Collavre
  class InboxRoutesTest < ActionDispatch::IntegrationTest
    setup do
      @user = users(:one)
      @inbox = @user.inbox_creative
      @work = Creative.create!(user: @user, description: "Checkout")
      @topic = @inbox.topics.create!(user: @user, name: "Checkout")
      @topic.comments.create!(user: @user, creative: @inbox, content: "Checkout sample", skip_dispatch: true)
      sign_in_as(@user, password: "password")
    end

    test "Main refuses unclassified sends and new topics persist only with a message" do
      assert_no_difference "Comment.count" do
        [ nil, @inbox.main_topic.id ].each do |id|
          post_message(@inbox, id)
          assert_response :conflict
        end
      end
      assert_no_difference "Topic.count" do
        post_message(@inbox, nil, "", inbox_route: "1", inbox_title: "Empty")
        assert_response :unprocessable_entity
      end
      post_message(@inbox, nil, "First", inbox_route: "1", inbox_title: "Checkout")
      assert_response :created
      assert_equal "Checkout 2", @inbox.topics.find(response.headers["X-Inbox-Topic"]).name
      assert_equal "First", @inbox.comments.find_by!(content: "First").content
    end

    test "rank only writable matches and recheck audience before sending" do
      other = users(:two)
      foreign = Creative.create!(user: other, description: "Checkout")
      CreativeShare.create!(creative: foreign, user: @user, permission: :read, shared_by: other)
      target = @work.topics.create!(user: @user, name: "Checkout retries")
      @topic.comments.create!(user: other, creative: @inbox, content: "Checkout confidential", private: true, skip_dispatch: true)
      post collavre.inbox_routes_path, params: { search_tokens: [ "Checkout" ] }, as: :json
      assert_response :success
      refute_includes response.body, "confidential"
      rows = response.parsed_body.fetch("matches")
      refute_includes rows.pluck("creative_id"), foreign.id
      row = rows.find { |r| r["topic_id"] == target.id }
      post_message(@work, target.id, "Follow up", inbox_route: "1", inbox_version: row.fetch("version"))
      assert_response :created
      assert_equal "Follow up", target.comments.last.content
      CreativeShare.create!(creative: @work, user: other, permission: :read, shared_by: @user)
      post_message(@work, target.id, "Changed", inbox_route: "1", inbox_version: row.fetch("version"))
      assert_response :conflict
    end

    test "finish keeps originals in a searchable private category and rejects stale moves" do
      revision = preview
      @topic.comments.first.update!(content: "Changed")
      finish(revision)
      assert_response :conflict
      finish(preview)
      assert_response :success
      assert_equal "Development", @topic.reload.creative.description
      assert_equal @inbox, @topic.creative.parent.parent
      assert_equal @topic.creative, @topic.comments.first.creative
      assert_includes InboxChat::Candidates.new(@user, [ "Checkout" ]).call.pluck(:topic_id), @topic.id
    end

    test "transfer the complete conversation into an existing topic" do
      target = @work.topics.create!(user: @user, name: "Existing")
      finish(preview, creative_id: @work.id, topic_id: target.id, version: InboxChat::Destinations.preview(@work)[:version])
      assert_response :success
      assert_equal "Checkout sample", target.comments.first.content
      assert_predicate @topic.reload, :archived?
    end

    test "advisor uses only known indices and respects no match" do
      advisor = InboxChat::Advisor.new(@user)
      candidates = [ { creative_id: @inbox.id, title: "Policy" } ]
      advisor.stub(:analyze, { "matches" => [ { "index" => -1 }, { "index" => 0, "reason" => "Relevant" }, { "index" => 0 } ] }) do
        assert_equal [ "Relevant" ], advisor.call("policy", candidates)[:matches].pluck(:reason)
      end
      advisor.stub(:analyze, { "matches" => [], "casual" => true }) do
        assert advisor.call("question", candidates)[:casual]
      end
    end

    test "copy only the reviewed summary and keep originals" do
      finish(preview, creative_id: @work.id, version: InboxChat::Destinations.preview(@work)[:version],
        title: "Decision", summary: "Reviewed result")
      assert_response :success
      assert_equal [ "Reviewed result" ], @work.topics.find_by!(name: "Decision").comments.pluck(:content)
      assert_equal [ "Checkout sample" ], @topic.comments.pluck(:content)
      assert_equal @inbox, @topic.reload.creative
    end

    test "refuse storing conversations in a shared category" do
      finish(preview)
      assert_response :success
      category = @topic.reload.creative
      CreativeShare.create!(creative: category, user: users(:two), permission: :read, shared_by: @user)
      @topic = @inbox.topics.create!(user: @user, name: "Another discussion")
      finish(preview)
      assert_response :conflict
      assert_equal @inbox, @topic.reload.creative
    end

    test "the configured model can reject candidates, generate labels and fail safely" do
      rows = [ { creative_id: @inbox.id, title: "Old topic" } ]
      advisor = InboxChat::Advisor.new(@user)
      client = Object.new
      def client.chat(_messages)
        { title: "  New   theme ", matches: [], category: "Design", casual: true }.to_json
      end
      IntegrationSettings::Resolver.stub(:get, "configured") do
        AiClient.stub(:new, client) do
          result = advisor.call("How?", rows)
          assert_equal "New theme", result[:title]
          assert_equal "Design", result[:category]
          assert_empty result[:matches]
          assert result[:casual]
          client.stub(:chat, "invalid") do
            assert_equal rows, advisor.call("How?", rows)[:matches]
          end
        end
      end
    end

    private

    def post_message(creative, id, text = "Message", **route)
      post collavre.creative_comments_path(creative), params: route.merge(comment: { content: text, topic_id: id })
    end

    def preview
      post collavre.inbox_routes_path, params: { source_id: @topic.id }, as: :json
      assert_response :success
      response.parsed_body.fetch("revision")
    end

    def finish(revision, **options)
      patch collavre.inbox_route_path(@topic), params: options.merge(revision: revision, category: "Development"), as: :json
    end
  end
end
