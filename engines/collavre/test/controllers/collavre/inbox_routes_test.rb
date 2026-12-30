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
      advisor.stub(:analyze, [ { "matches" => [ { "index" => -1 }, { "index" => 0, "reason" => "Relevant" }, { "index" => 0 } ] }, candidates ]) do
        assert_equal [ "Relevant" ], advisor.call("policy", candidates)[:matches].pluck(:reason)
      end
      advisor.stub(:analyze, [ { "matches" => [], "casual" => true }, candidates ]) do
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

    test "store conversations when the inbox is shared with its onboarded agent" do
      agent = users(:two)
      InboxAgentTopic.create!(@inbox, agent)
      2.times do |index|
        @topic = @inbox.topics.create!(user: @user, name: "Discussion #{index}")
        finish(preview)
        assert_response :success
        assert_equal "Development", @topic.reload.creative.description
        assert_equal [ agent.id ], @topic.creative.all_shared_users(:read).map(&:user_id)
      end
    end

    test "refuse storage visible to anyone who cannot read the inbox" do
      InboxAgentTopic.create!(@inbox, users(:two))
      finish(preview)
      assert_response :success
      CreativeShare.create!(creative: @topic.reload.creative, user: users(:three), permission: :read, shared_by: @user)
      @topic = @inbox.topics.create!(user: @user, name: "Another discussion")
      finish(preview)
      assert_response :conflict
      assert_equal @inbox, @topic.reload.creative
    end

    test "conversation preview uses the source topic agent over the inbox default" do
      share_agent("Default")
      chosen = share_agent("Chosen")
      @topic.set_primary_agent!(chosen)
      calls = []
      client = Object.new
      def client.chat(*) = '{"title":"From agent"}'
      AiClient.stub(:new, ->(**options) { calls << options; client }) do
        preview
        assert_equal "From agent", response.parsed_body["title"]
      end
      assert_equal [ chosen ], calls.map { |options| options.dig(:context, :user) }
    end

    test "advisor calls stay out of the working session of the topic" do
      share_agent("Default")
      contexts = []
      client = Object.new
      def client.chat(*) = "{}"
      AiClient.stub(:new, ->(**options) { contexts << options[:context]; client }) { 2.times { preview } }
      assert_equal 2, contexts.pluck(:evaluation_session_id).compact.uniq.size
      contexts.each do |context|
        assert_equal @user, context[:requester]
        # Either key routes the provider session, and OpenClaw's callback, to the topic.
        assert_empty context.slice(:creative, :topic_id).compact
      end
    end

    test "chat excerpts reach only agents with feedback access while documents need read" do
      agent = share_agent("Default")
      share = CreativeShare.create!(creative: @work, user: agent, permission: :read, shared_by: @user)
      topic = @work.topics.create!(user: @user, name: "Checkout retries")
      topic.comments.create!(user: @user, creative: @work, content: "Checkout chat detail", skip_dispatch: true)
      sent = []
      client = Object.new
      client.define_singleton_method(:chat) { |messages| sent << messages.to_json; '{"matches":[]}' }
      AiClient.stub(:new, client) do
        rows = InboxChat::Candidates.new(@user, [ "Checkout" ]).call
        result = InboxChat::Advisor.new(@user).call("Checkout", rows)
        assert_includes result[:matches].pluck(:topic_id), topic.id
        share.update!(permission: :feedback)
        InboxChat::Advisor.new(@user).call("Checkout", rows)
      end
      refute_includes sent.first, "Checkout chat detail"
      refute_includes sent.first, "Checkout retries"
      assert_includes sent.first, Search::SourceText.creative(@work).to_json[1..-2]
      assert_includes sent.last, "Checkout chat detail"
    end

    test "a topic agent without feedback access cannot analyze the conversation" do
      agent = share_agent("Revoked")
      @topic.set_primary_agent!(agent)
      CreativeShare.find_by!(creative: @inbox, user: agent).update!(permission: :read)
      AiClient.stub(:new, ->(*) { flunk "agent lost access" }) do
        preview
        assert_nil response.parsed_body["title"]
        assert_equal "Checkout sample", response.parsed_body["summary_fallback"]
      end
    end

    test "no agent uses local search even with a configured server key" do
      rows = [ { creative_id: @inbox.id, title: "Existing" } ]
      IntegrationSettings::Resolver.stub(:get, "configured") do
        AiClient.stub(:new, ->(*) { flunk "unexpected server model" }) do
          assert_equal rows, InboxChat::Advisor.new(@user).call("Hello", rows)[:matches]
        end
      end
    end

    test "the configured model can reject candidates, generate labels and fail safely" do
      rows = [ { creative_id: @inbox.id, title: "Old topic" } ]
      advisor = InboxChat::Advisor.new(@user)
      client = Object.new
      def client.chat(_messages)
        { title: "  New   theme ", matches: [], category: "Design", casual: true }.to_json
      end
      agent = share_agent("Default")
      build = lambda do |**options|
        assert_equal agent, options.dig(:context, :user)
        assert_equal agent.llm_vendor, options[:vendor]
        assert_equal agent.llm_model, options[:model]
        assert_equal agent.llm_api_key, options[:llm_api_key]
        assert_equal 8, options[:request_timeout_seconds].call
        refute options[:log_interactions]
        client
      end
      AiClient.stub(:new, build) do
        client.stub(:chat, ->(messages) {
          refute_includes messages.to_json, "Restricted"
          '{"matches":[{"index":0}]}'
        }) do
          restricted = { creative_id: @work.id, title: "Restricted" }
          result = advisor.call("How?", [ restricted, *rows ])
          assert_equal "Old topic", result[:matches].first[:title]
        end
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

    test "messages arriving during analysis invalidate a transfer" do
      advisor = InboxChat::Advisor.new(@user)
      analyze = lambda do |*|
        @topic.comments.create!(user: @user, creative: @inbox, content: "Unreviewed", skip_dispatch: true)
        {}
      end
      revision = InboxChat::Advisor.stub(:new, ->(*) { advisor }) { advisor.stub(:call, analyze) { preview } }
      finish(revision, creative_id: @work.id, version: InboxChat::Destinations.preview(@work)[:version])
      assert_response :conflict
      assert_empty @work.comments
      assert_equal @inbox, @topic.reload.creative
    end

    test "recent keywords reach the advisor even after a long title and opening" do
      @topic.update!(name: "An early discussion about checkout policy")
      target = @work.topics.create!(user: @user, name: "Webhook")
      @topic.comments.create!(user: @user, creative: @inbox, content: "Webhook retries", skip_dispatch: true)
      preview
      assert_includes response.parsed_body.fetch("matches").pluck("topic_id"), target.id
    end

    test "audience changes after initial validation block new and existing topics" do
      target = @work.topics.create!(user: @user, name: "Existing")
      original = InboxChat::Destinations.method(:valid?)
      [ nil, target.id ].each_with_index do |id, index|
        version = InboxChat::Destinations.preview(@work)[:version]
        change = lambda do |*args|
          original.call(*args).tap do |valid|
            CreativeShare.create!(creative: @work, user: users(index.zero? ? :two : :three),
              permission: :read, shared_by: @user) if valid
          end
        end
        assert_no_difference [ "Comment.where(content: 'Changed').count", "@work.topics.count" ] do
          InboxChat::Destinations.stub(:valid?, change) do
            post_message(@work, id, "Changed", inbox_route: "1", inbox_title: "New", inbox_version: version)
          end
        end
        assert_response :conflict
      end
    end

    test "confirmed mention grants follow the locked audience check" do
      recipient = users(:two)
      recipient.update!(searchable: true)
      post_message(@work, nil, "@#{recipient.email} hello", inbox_route: "1", inbox_title: "Invite",
        inbox_version: InboxChat::Destinations.preview(@work)[:version], check_feedback: "1",
        confirmed_feedback_ids: recipient.id.to_s)
      assert_response :created
      assert @work.has_permission?(recipient, :feedback)
    end

    # Ordinary comment creation locks its topic, then updates the creative's
    # counter. Taking these rows the other way round deadlocks on PostgreSQL.
    test "routing into an existing topic locks it before its creative" do
      locks = topic_locks_before_creatives do
        post_message(@inbox, @topic.id, "Follow up", inbox_route: "1")
        assert_response :created
      end
      assert_includes locks.flat_map(&:last), @topic.id
    end

    test "storing a conversation locks its sub-topics before any creative" do
      sub_topic = @inbox.topics.create!(user: @user, name: "Aside", parent_topic: @topic)
      revision = preview
      locks = topic_locks_before_creatives { finish(revision) }
      assert_response :success
      assert(locks.any? { |sql, ids| sql.include?("parent_topic_id") && ids.include?(@topic.id) })
      assert_equal @topic.reload.creative, sub_topic.reload.creative
    end

    test "merging a conversation locks the destination topic before any creative" do
      target = @inbox.topics.create!(user: @user, name: "Existing")
      revision = preview
      locks = topic_locks_before_creatives { finish(revision, creative_id: @inbox.id, topic_id: target.id) }
      assert_response :success
      assert_includes locks.flat_map(&:last), target.id
      assert_equal [ "Checkout sample" ], target.comments.pluck(:content)
    end

    # TopicMove locks its source and target creatives in id order.
    test "transferring locks the inbox and destination creatives together in id order" do
      revision = preview
      version = InboxChat::Destinations.preview(@work)[:version]
      locks = locking_reads { finish(revision, creative_id: @work.id, version: version) }
      assert_response :success
      sql, ids = locks.find { |statement, _| statement.include?('FROM "creatives"') }
      assert_empty [ @inbox.id, @work.id ] - ids
      assert_match(/ORDER BY "creatives"."id" ASC/, sql)
    end

    private

    # SQLite drops FOR UPDATE, so mark locking reads with a comment to see them.
    # Returns [ sql, bound values ] of each, in execution order.
    def locking_reads(&block)
      locks = []
      record = lambda do |event|
        sql = event.payload[:sql]
        locks << [ sql, event.payload[:type_casted_binds].to_a ] if sql.include?("/* locked */")
      end
      mark = ->(_node, collector) { collector << "/* locked */" }
      ActiveSupport::Notifications.subscribed(record, "sql.active_record") do
        ActiveRecord::Base.connection.visitor.stub(:visit_Arel_Nodes_Lock, mark, &block)
      end
      locks
    end

    def topic_locks_before_creatives(&block)
      locks = locking_reads(&block)
      first_creative = locks.index { |sql, _| sql.include?('FROM "creatives"') }
      assert first_creative, "expected a creative lock"
      locks.first(first_creative).select { |sql, _| sql.include?('FROM "topics"') }
    end

    def post_message(creative, id, text = "Message", **route)
      post collavre.creative_comments_path(creative), params: route.merge(comment: { content: text, topic_id: id })
    end

    def share_agent(name)
      agent = User.create!(name: name, email: "#{name}@example.com", password: "password123",
        llm_vendor: "openai", llm_model: "gpt-4o-mini", llm_api_key: "agent-key")
      InboxAgentTopic.create!(@inbox, agent)
      agent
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
