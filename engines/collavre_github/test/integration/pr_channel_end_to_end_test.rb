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

    test "webhook drops matching raw comments before dispatch and remembers their key" do
      data = { "kind" => "workflow_rule", "workflow_rule" => { "on" => "pre_routing", "handler" => { "type" => "drop" },
        "when" => { "liquid" => "comment.author_login == 'alice' and comment.event == 'issue_comment'",
                    "body_pattern" => "^please rename$" } } }
      rule = Collavre::Creative.create!(user: @user, description: "Filter", data: Collavre::Workflow::HookAuthorization.stamp(data, @user))
      @creative.update!(data: { "context_ids" => [ rule.id ] })
      assert_not_includes post_comment_webhook(github_uid: 1, expected: 0), "comment_created"
      assert_response :ok
      assert_equal [ "issue_comment:9" ], @channel.reload.config["discussion_event_ids"]
      @creative.update!(data: {})
      assert_not_includes post_comment_webhook(github_uid: 1, expected: 0), "comment_created"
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

    test "unregistered commenter's webhook comment routes as Channel" do
      dispatched_events = post_comment_webhook(github_uid: 1)

      assert_response :ok
      assert_includes dispatched_events, "comment_created"
      assert_equal Collavre::Channel.bot_user, Collavre::Comment.where(topic_id: @topic.id).last.user
      assert_equal "PR #321", @channel.reload.latest_label
    end

    test "a polled bot review enters normal routing once without a registered owner" do
      review = { "id" => 77, "user" => { "id" => 42, "type" => "Bot", "login" => "codex[bot]" },
                 "body" => "Please fix the fallback", "state" => "commented" }
      payloads = []
      capture = ->(event, payload, **) { payloads << payload[:comment] if event == "comment_created"; [] }
      Collavre::SystemEvents::Dispatcher.stub(:dispatch, capture) do
        2.times do
          @channel.deliver_event!(event: "pull_request_review", payload: { "action" => "submitted", "review" => review })
        end
      end

      assert_equal 1, payloads.size
      assert_not payloads.sole[:always_route]
      assert_equal Collavre::Channel.bot_user, Collavre::Comment.where(topic_id: @topic.id).sole.user
    end

    test "only inline review comments force routing for the same bot and body" do
      comment = { "id" => 78, "user" => { "id" => 42, "login" => "codex[bot]" },
                  "body" => "The fallback drops the last item." }
      payload = { "action" => "created", "comment" => comment, "issue" => { "pull_request" => {} } }
      payloads = []
      capture = ->(event, payload, **) { payloads << payload[:comment] if event == "comment_created"; [] }
      Collavre::SystemEvents::Dispatcher.stub(:dispatch, capture) do
        @channel.deliver_event!(event: "issue_comment", payload: payload)
        comment.merge!("path" => "app.rb", "line" => 12)
        @channel.deliver_event!(event: "pull_request_review_comment", payload: payload)
      end

      assert_equal 2, payloads.size
      assert_not payloads.first[:always_route]
      assert_equal true, payloads.last[:always_route]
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
    # system events it dispatched. Expected count reflects filtering and deduplication.
    def post_comment_webhook(github_uid:, expected: 1)
      payload = {
        action: "created",
        comment: {
          id: 9,
          body: "please rename",
          user: { login: "alice", type: "User", id: github_uid }
        },
        issue: { number: 321, pull_request: {} },
        repository: { full_name: @link.repository_full_name }
      }.to_json
      sig = "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", @link.webhook_secret, payload)

      dispatched_events = []
      Collavre::SystemEvents::Dispatcher.stub(:dispatch, ->(event, _ctx, **) { dispatched_events << event; [] }) do
        assert_difference -> { Collavre::Comment.where(topic_id: @topic.id).count }, expected do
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
