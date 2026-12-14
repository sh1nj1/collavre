require_relative "../test_helper"

module CollavreGithub
  class PrChannelEndToEndTest < ActionDispatch::IntegrationTest
    setup do
      @user = users(:one)
      @creative = creatives(:tshirt)
      @account = CollavreGithub::Account.create!(
        user: @user,
        github_uid: "12345",
        login: "testuser",
        name: "Test",
        token: "test-token"
      )
      @link = CollavreGithub::RepositoryLink.create!(
        creative: @creative,
        github_account: @account,
        repository_full_name: "owner/repo",
        repository_id: 123
      )
      @topic = Collavre::Topic.create!(creative: @creative, user: @user, name: "T")
      @channel = GithubPrChannel.create!(
        topic: @topic,
        config: { "repo_full_name" => @link.repository_full_name, "pr_number" => 321 }
      )
    end

    test "registered member's webhook comment → channel → orchestration dispatch" do
      CollavreGithub::RepositoryMembership.create!(github_account: @account, github_repository_link: @link)
      stub_github_repository(@link.repository_full_name, id: 123)

      dispatched_events = post_comment_webhook(github_uid: 12345)

      assert_response :ok
      assert_includes dispatched_events, "comment_created",
        "A registered member's comment must trigger orchestration"
      assert_equal @user, Collavre::Comment.where(topic_id: @topic.id).last.user
      assert_equal "PR #321", @channel.reload.latest_label
    end

    test "a bot routes as Channel to all registered owners regardless of their personal settings" do
      other = Account.create!(user: users(:two), github_uid: "888", login: "member", token: "other",
        agent_access_enabled: false)
      [ @account, other ].each { |account| RepositoryMembership.create!(github_account: account, github_repository_link: @link) }

      assert_includes post_comment_webhook(github_uid: 1, type: "Bot"), "comment_created"
      assert_equal Collavre::Channel.bot_user, Collavre::Comment.where(topic: @topic).last.user
      assert_equal [ @user.id, other.user_id ].sort, @dispatch.fetch(:routing_owner_ids).sort
      assert @dispatch[:always_route]
      other.update!(token_revoked_at: Time.current)
      assert_equal [ @user.id ], RepositoryMembership.routing_owner_ids(@creative, "Owner/Repo")
    end

    test "bot dispatch requires both connector settings and current membership" do
      assert_not_includes post_comment_webhook(github_uid: 1, type: "Bot", id: 10), "comment_created"
      RepositoryMembership.create!(github_account: @account, github_repository_link: @link)
      @link.update!(owner_delegation_enabled: false)
      assert_not_includes post_comment_webhook(github_uid: 1, type: "Bot", id: 11), "comment_created"
      @link.update!(owner_delegation_enabled: true)
      @account.update!(agent_access_enabled: false)
      assert_not_includes post_comment_webhook(github_uid: 1, type: "Bot", id: 12), "comment_created"
    end

    test "polled reviews use the same scope and edited or mismatched events stay silent" do
      RepositoryMembership.create!(github_account: @account, github_repository_link: @link)
      review = { "id" => 100, "user" => { "id" => 1, "login" => "codex[bot]", "type" => "Bot" }, "body" => "Fix this" }
      payload = { "action" => "submitted", "review" => review }
      dispatches = []
      callback = ->(_event, ctx, **) { dispatches << ctx[:comment]; [] }
      Collavre::SystemEvents::Dispatcher.stub(:dispatch, callback) do
        @channel.deliver_event!(event: "pull_request_review", payload: payload)
        review["id"] = 101
        @channel.deliver_event!(event: "pull_request_review", payload: payload.merge("sender" => { "id" => 2 }))
        review.merge!("id" => 102, "updated_at" => "later", "created_at" => "earlier")
        @channel.deliver_event!(event: "pull_request_review", payload: payload)
      end
      assert_equal [ @user.id ], dispatches.sole.fetch(:routing_owner_ids)
    end

    test "saving an unchanged link preserves a leave and an explicit opt-out" do
      @link.update!(owner_delegation_enabled: false)
      RepositoryLink.connect!(link: @link, creative: @creative, account: @account, identity: nil)
      assert_not @link.reload.owner_delegation_enabled?
      assert_not RepositoryMembership.exists?(github_repository_link: @link)
    end

    test "unregistered commenter's webhook comment is shown without orchestration dispatch" do
      dispatched_events = post_comment_webhook(github_uid: 1)

      assert_response :ok
      assert_not_includes dispatched_events, "comment_created",
        "An unregistered GitHub author must not reach the AI"
      assert_equal "PR #321", @channel.reload.latest_label
    end

    test "redelivered pull_request.closed webhook only injects one closing comment" do
      payload = {
        action: "closed",
        pull_request: { number: 321, merged: true, html_url: "https://github.com/owner/repo/pull/321" },
        repository: { full_name: @link.repository_full_name }
      }.to_json
      sig = "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", @link.webhook_secret, payload)
      headers = {
        "Content-Type" => "application/json",
        "X-GitHub-Event" => "pull_request",
        "X-Hub-Signature-256" => sig
      }

      Collavre::SystemEvents::Dispatcher.stub(:dispatch, ->(_event, _ctx, **) { [] }) do
        # GitHub redelivers a webhook when the receiver 5xx's. The second
        # delivery must short-circuit (row lock + state re-check) instead of
        # injecting another "PR #321 was merged" comment into the topic.
        assert_difference -> { Collavre::Comment.where(topic_id: @topic.id).count }, 1 do
          2.times { post "/github/webhooks", params: payload, headers: headers }
        end
      end

      assert_predicate @channel.reload, :detached?
      assert_equal "merged", @channel.pr_state
    end

    private

    # Delivers an issue_comment webhook authored by +github_uid+ and returns the
    # system events it dispatched. The comment is always injected into the topic.
    def post_comment_webhook(github_uid:, type: "User", id: 9)
      payload = {
        action: "created",
        comment: {
          id: id,
          body: "please rename",
          user: { login: "alice", type: type, id: github_uid }
        },
        issue: { number: 321, pull_request: {} },
        repository: { full_name: @link.repository_full_name }
      }.to_json
      sig = "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", @link.webhook_secret, payload)

      dispatched_events = []
      callback = lambda do |event, ctx, **|
        dispatched_events << event
        @dispatch = ctx[:comment]
        []
      end
      Collavre::SystemEvents::Dispatcher.stub(:dispatch, callback) do
        assert_difference -> { Collavre::Comment.where(topic_id: @topic.id).count }, 1 do
          post "/github/webhooks",
            params: payload,
            headers: {
              "Content-Type" => "application/json",
              "X-GitHub-Event" => "issue_comment",
              "X-Hub-Signature-256" => sig
            }
        end
      end
      dispatched_events
    end
  end
end
