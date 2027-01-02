require_relative "../../test_helper"

module CollavreGithub
  class PrBlockerSweepJobTest < ActiveSupport::TestCase
    setup do
      user = users(:one)
      @parent = Collavre::Creative.create!(description: "Repository", user: user)
      @creative = Collavre::Creative.create!(description: "Task", parent: @parent, user: user)
      @topic = Collavre::Topic.create!(name: "PR", creative: @creative, user: user)
      @channel = GithubPrChannel.create!(topic: @topic, config: { "repo_full_name" => "owner/repo", "pr_number" => 42 })
      account = create_github_account(user)
      @link = RepositoryLink.create!(
        creative: @parent, github_account: account, repository_full_name: "Owner/Repo", repository_id: 123
      )
      @api = "https://api.github.com/repos/owner/repo"
      stub_pr(mergeable: false)
      stub_checks("sha1")
      stub_discussion
    end

    test "polls only the first topic sharing a repository link" do
      other = @parent.topics.create!(user: users(:one), name: "Duplicate")
      GithubPrChannel.create!(topic: other, config: @channel.config)
      PrBlockerSweepJob.perform_now
      assert_equal 1, topic_comments.count
      assert_empty other.comments
    end

    test "all scheduled sweeps share a concurrency key" do
      key = PrBlockerSweepJob.new.concurrency_key
      assert_includes key, "github-pr-blocker-sweep"
      assert_equal key, PrBlockerSweepJob.new.concurrency_key
    end

    test "posts conflicts and failed checks in the attached topic once" do
      stub_checks("sha1", runs: [
        { id: 1, name: "Rails", status: "completed", conclusion: "failure" },
        { id: 2, name: "Lint", status: "completed", conclusion: "success" },
        { id: 3, name: "Queued", status: "queued" }
      ], statuses: [
        { id: 4, context: "External CI", state: "error" },
        { id: 5, context: "Deploy", state: "pending" }
      ])

      @channel.update!(config: @channel.config.merge("monitor_user_id" => users(:one).id))
      dispatched = []
      dispatch = lambda do |event, payload, **|
        dispatched << [ event, payload ]
        []
      end
      Collavre::SystemEvents::Dispatcher.stub(:dispatch, dispatch) do
        assert_difference -> { topic_comments.count }, 2 do
          PrBlockerSweepJob.perform_now
          PrBlockerSweepJob.perform_now
        end
      end

      conflict, checks = topic_comments.order(:id).to_a
      assert_includes conflict.content, "has a merge conflict"
      assert_includes checks.content, "Rails, External CI"
      assert_includes checks.content, "/pull/42/checks"
      assert_equal Collavre::Channel::BOT_EMAIL, checks.user.email
      assert_not checks.private?
      assert_equal @channel.pr_url, @channel.reload.latest_link
      assert_equal %w[comment_created comment_created], dispatched.map(&:first)
      assert_equal [ users(:one).id ] * 2, dispatched.map { |_, payload| payload.fetch(:workspace_user_id) }
      assert_equal [ conflict.id, checks.id ], dispatched.map { |_, payload| payload.dig(:comment, :id) }
      assert_equal [ @topic.id, @topic.id ], dispatched.map { |_, payload| payload.dig(:topic, :id) }
    end

    test "a missing or unauthorized monitor never borrows the bot or topic owner's workspace" do
      dispatched = []
      capture = ->(_event, payload, **) { dispatched << payload.fetch(:workspace_user_id); [] }
      Collavre::SystemEvents::Dispatcher.stub(:dispatch, capture) do
        PrBlockerSweepJob.perform_now
        @channel.reload.update!(config: @channel.config.except("pr_blockers").merge("monitor_user_id" => users(:two).id))
        PrBlockerSweepJob.perform_now
      end
      assert_equal [ nil, nil ], dispatched
    end

    test "polling drops bot status updates across discussion types and preserves actual feedback" do
      stub_pr(mergeable: true)
      data = { "kind" => "workflow_rule", "workflow_rule" => { "on" => "pre_routing", "handler" => { "type" => "drop" },
        "when" => { "liquid" => "comment.author_login == 'ci[bot]'", "body_pattern" => "^building$" } } }
      rule = Collavre::Creative.create!(user: users(:one), description: "Filter",
        data: Collavre::Workflow::HookAuthorization.stamp(data, users(:one)))
      @creative.update!(data: { "context_ids" => [ rule.id ] })
      recent = (@channel.created_at + 1.second).iso8601
      status = { id: 10, created_at: recent, body: "building", user: { login: "ci[bot]" } }
      review = status.merge(submitted_at: recent, state: "COMMENTED")
      stub_discussion(comments: [ status ], inline: [ status.merge(path: "app.rb", line: 4) ],
        reviews: [ review, review.merge(id: 11, body: "Fix the fallback") ])
      2.times { PrBlockerSweepJob.perform_now }
      assert_includes topic_comments.sole.content, "Fix the fallback"
      assert_equal %w[issue_comment:10 pull_request_review:10 pull_request_review:11 pull_request_review_comment:10],
        @channel.reload.config.fetch("discussion_event_ids").sort
    end

    test "reconciles all three discussion events and shares webhook deduplication" do
      stub_pr(mergeable: true)
      recent = (@channel.created_at + 1.second).iso8601
      author = { login: "reviewer" }
      issue_comment = { id: 10, created_at: recent, body: "General feedback", user: author }
      inline_comment = { id: 10, created_at: recent, body: "Inline feedback", user: author, path: "app.rb", line: 4 }
      review = { id: 10, submitted_at: recent, state: "CHANGES_REQUESTED", body: "Review feedback", user: author }
      stub_discussion(
        comments: [ issue_comment, issue_comment.merge(id: 11, created_at: (@channel.created_at - 1.second).iso8601) ],
        reviews: [ review, review.except(:submitted_at).merge(id: 11, state: "PENDING") ]
      )

      comments_url = "#{@api}/pulls/42/comments"
      next_page = "#{comments_url}?page=2"
      stub_request(:get, %r{#{comments_url}})
        .to_return(json([]).tap do |response|
          response[:headers]["Link"] = %(<#{next_page}>; rel="next")
          response[:headers]["X-RateLimit-Remaining"] = "100"
        end)
      stub_request(:get, next_page).to_return(json([ inline_comment ]))

      assert_difference -> { topic_comments.count }, 3 do
        deliver("issue_comment", action: "created", issue: { pull_request: {} }, comment: issue_comment)
        PrBlockerSweepJob.perform_now
        PrBlockerSweepJob.perform_now
        deliver("pull_request_review_comment", action: "created", comment: inline_comment)
        deliver("pull_request_review", action: "submitted", review: review)
      end

      contents = topic_comments.pluck(:content)
      assert_equal 1, contents.count { |content| content.include?("General feedback") }
      assert_equal 1, contents.count { |content| content.include?("Inline feedback") }
      assert_equal 1, contents.count { |content| content.include?("Review feedback") && content.include?("changes_requested") }
    end

    test "starts legacy channels after their last delivered message" do
      earlier = @channel.created_at + 1.second
      last_event = earlier + 1.second
      @channel.update!(config: @channel.config.except("discussion_poll_since"), last_event_at: last_event)
      author = { login: "alice" }
      stub_pr(mergeable: true)
      stub_discussion(comments: [
        { id: 1, created_at: earlier.iso8601, user: author, body: "Old feedback" },
        { id: 2, created_at: (last_event + 1.second).iso8601, user: author, body: "Missed feedback" }
      ])

      assert_difference -> { topic_comments.count }, 1 do
        PrBlockerSweepJob.perform_now
        PrBlockerSweepJob.perform_now
      end
      assert_includes topic_comments.last.content, "Missed feedback"
      assert_equal last_event.iso8601(6), @channel.reload.config["discussion_poll_since"]
    end

    test "continues with other events if one discussion endpoint fails" do
      stub_request(:get, %r{#{@api}/issues/42/comments}).to_return(status: 403)
      stub_request(:get, %r{#{@api}/pulls/42/comments}).to_return(json([
        { id: 15, created_at: (@channel.created_at + 1.second).iso8601, user: { login: "alice" }, body: "Inline feedback" }
      ]))

      assert_difference -> { topic_comments.count }, 2 do
        PrBlockerSweepJob.perform_now
      end
      assert topic_comments.any? { |comment| comment.content.include?("Inline feedback") }
    end

    test "waits for mergeability and reports a conflict again after recovery" do
      stub_pr(mergeable: nil)
      assert_no_difference -> { topic_comments.count } do
        PrBlockerSweepJob.perform_now
      end
      stub_pr(mergeable: false)
      assert_difference -> { topic_comments.count }, 1 do
        PrBlockerSweepJob.perform_now
        stub_pr(mergeable: nil)
        PrBlockerSweepJob.perform_now
        stub_pr(mergeable: false)
        PrBlockerSweepJob.perform_now
      end
      stub_pr(mergeable: true)
      PrBlockerSweepJob.perform_now
      stub_pr(mergeable: false)
      assert_difference -> { topic_comments.count }, 1 do
        PrBlockerSweepJob.perform_now
      end
    end

    test "reports failed reruns and resets check tracking on a new head" do
      assert_difference -> { topic_comments.count }, 3 do
        stub_pr(mergeable: true)
        stub_checks("sha1", runs: [ failed_run("2026-11-26T00:00:00Z") ])
        PrBlockerSweepJob.perform_now
        stub_checks("sha1", runs: [ failed_run("2026-11-26T00:05:00Z") ])
        PrBlockerSweepJob.perform_now
        stub_pr(mergeable: true, head: "sha2")
        stub_checks("sha2", runs: [ failed_run("2026-11-26T00:10:00Z") ])
        PrBlockerSweepJob.perform_now
      end
    end

    test "skips detached, unlinked, unverified, mismatched and closed PRs" do
      assert_no_difference -> { topic_comments.count } do
        @channel.detach!
        PrBlockerSweepJob.perform_now
        assert_not_requested :get, "#{@api}/pulls/42"
        @channel.update!(state: :active)
        @link.update!(repository_id: nil)
        PrBlockerSweepJob.perform_now
        assert_not_requested :get, "#{@api}/pulls/42"
        @link.update!(repository_id: 999)
        PrBlockerSweepJob.perform_now
        @link.update!(repository_id: 123)
        stub_pr(mergeable: false, state: "closed")
        PrBlockerSweepJob.perform_now
        assert_not_requested :get, check_runs_url("sha1")
        @link.destroy!
        PrBlockerSweepJob.perform_now
      end
    end

    test "a failed checks request does not suppress a conflict or another CI source" do
      stub_request(:get, check_runs_url("sha1")).to_return(status: 403)
      stub_request(:get, commit_status_url("sha1"))
        .to_return(json(statuses: [ { id: 7, state: "failure", context: "External CI" } ]))
      assert_difference -> { topic_comments.count }, 2 do
        PrBlockerSweepJob.perform_now
      end
    end

    test "includes failed statuses from later GitHub pages" do
      first_page = commit_status_url("sha1")
      next_page = "#{@api}/commits/sha1/status?page=2"
      stub_pr(mergeable: true)
      stub_request(:get, first_page).to_return(json(statuses: []).tap do |response|
        response[:headers]["Link"] = %(<#{next_page}>; rel="next")
        response[:headers]["X-RateLimit-Remaining"] = "100"
      end)
      stub_request(:get, next_page)
        .to_return(json(statuses: [ { id: 7, state: "failure", context: "External CI" } ]))

      assert_difference -> { topic_comments.count }, 1 do
        PrBlockerSweepJob.perform_now
      end
      assert_includes topic_comments.last.content, "External CI"
    end

    test "a failed commit status request does not suppress check run failures" do
      stub_pr(mergeable: true)
      stub_checks("sha1", runs: [ failed_run("2026-11-26T00:00:00Z") ])
      stub_request(:get, commit_status_url("sha1")).to_return(status: 403)

      assert_difference -> { topic_comments.count }, 1 do
        PrBlockerSweepJob.perform_now
      end
      assert_includes topic_comments.last.content, "Rails"
    end

    test "does not post when the channel is dismissed during the GitHub request" do
      stub_request(:get, commit_status_url("sha1")).to_return do
        @channel.dismiss!
        json(statuses: [])
      end

      assert_no_difference -> { topic_comments.count } do
        PrBlockerSweepJob.perform_now
      end
    end

    test "continues the sweep when a monitored channel cannot be checked" do
      GithubPrChannel.create!(
        topic: @topic, config: { "repo_full_name" => "owner/repo", "pr_number" => 12 }
      )
      stub_request(:get, "#{@api}/pulls/12").to_return(json(state: "open"))
      stub_request(:get, "#{@api}/pulls/42").to_return(json(state: "open", base: { repo: { id: 123 } }, head: { sha: nil }))

      assert_no_difference -> { topic_comments.count } do
        PrBlockerSweepJob.perform_now
      end
      assert_requested :get, "#{@api}/pulls/12"
      assert_requested :get, "#{@api}/pulls/42"
      assert_not_requested :get, check_runs_url("sha1")
    end

    test "checked rules publish once per rising edge and route custom events without a source comment" do
      stub_pr(mergeable: true)
      install_rules('pr.likes contains "chatgpt-codex-connector[bot]"')
      reactions = [ { content: "+1", user: { login: "chatgpt-codex-connector[bot]" } } ]
      stub_request(:get, %r{#{@api}/issues/42/reactions}).to_return(
        json(reactions), json(reactions), { status: 503 }, json(reactions), json([]), json(reactions)
      )
      executions = Collavre::Workflow::Execution.where(rule_id: @subscriber.id)
      assert_difference -> { executions.count }, 2 do
        6.times { PrBlockerMonitor.new(@channel).call }
      end
      context = executions.last.context
      assert_equal @channel.id, context["source_channel_id"]
      assert_equal "github.mergeable", context["event_name"]
      assert_equal "workflow", context.dig("event", "source")
      assert_equal [ "Update", "**Details**", "dev", "main", false ],
        context["pr"].values_at("title", "description", "author", "base", "draft")
      assert_equal 42, context.dig("pr", "number")
      assert_equal "unknown", context.dig("pr", "ci")
      assert_equal false, context.dig("pr", "conflict")
      assert_empty topic_comments
    end

    test "a keyed rule fires on a changed head and on subsequent rising edges" do
      install_rules("pr.mergeable", transition_key: "{{ pr.number }}:{{ pr.head }}")
      stub_request(:get, %r{#{@api}/issues/42/reactions}).to_return(json([]))
      executions = Collavre::Workflow::Execution.where(rule_id: @subscriber.id)
      stub_checks("sha2")
      [ [ "sha1", true, 1 ], [ "sha1", true, 1 ], [ "sha2", true, 2 ], [ "sha2", true, 2 ],
        [ "sha1", false, 2 ], [ "sha1", true, 3 ] ].each do |head, ready, count|
        stub_pr(mergeable: ready, head: head)
        PrBlockerMonitor.new(@channel).call
        assert_equal count, executions.count
        assert_equal({ "key" => "42:#{head}", "matched" => ready }, @channel.reload.config.dig("pr_rule_matches", @emitter.id.to_s))
      end
    end

    test "failed and blank key evaluations preserve the last match and skip dispatch" do
      install_rules("true", transition_key: "{% if pr.mergeable %}{{ pr.missing }}{% endif %}")
      stub_request(:get, %r{#{@api}/issues/42/reactions}).to_return(json([]))
      previous = { @emitter.id.to_s => { "key" => "sha1", "matched" => false } }
      @channel.update!(config: @channel.config.merge("pr_rule_matches" => previous))
      assert_no_difference -> { Collavre::Workflow::Execution.where(rule_id: @subscriber.id).count } do
        [ true, false ].each do |ready|
          stub_pr(mergeable: ready)
          PrBlockerMonitor.new(@channel).call
          assert_equal previous, @channel.reload.config["pr_rule_matches"]
        end
      end
    end

    test "removing a key preserves the last result across head changes" do
      install_rules("true")
      stub_request(:get, %r{#{@api}/issues/42/reactions}).to_return(json([]))
      previous = { @emitter.id.to_s => { "key" => "old", "matched" => true } }
      @channel.update!(config: @channel.config.merge("pr_rule_matches" => previous))
      assert_no_difference -> { Collavre::Workflow::Execution.where(rule_id: @subscriber.id).count } do
        PrBlockerMonitor.new(@channel).call
        stub_pr(mergeable: true, head: "sha2")
        stub_checks("sha2")
        PrBlockerMonitor.new(@channel).call
      end
      assert_equal true, @channel.reload.config.dig("pr_rule_matches", @emitter.id.to_s)
    end

    test "checked rules see historical comments, review decisions and CI" do
      install_rules('pr.last_comment.author == "codex" and pr.last_comment.body contains "clean"')
      stub_checks("sha1", runs: [ { status: "completed", conclusion: "success" } ])
      stub_discussion(comments: [ { id: 1, created_at: 1.day.ago.iso8601, user: { login: "codex" }, body: "clean" } ],
        reviews: [ { id: 2, submitted_at: 2.days.ago.iso8601, user: { login: "sam" }, state: "APPROVED" } ])
      stub_request(:get, %r{#{@api}/issues/42/reactions}).to_return(json([]))
      PrBlockerMonitor.new(@channel).call
      pr = Collavre::Workflow::Execution.find_by!(rule_id: @subscriber.id).context.fetch("pr")
      assert_equal "success", pr["ci"]
      assert_equal "approved", pr.dig("reviews", "sam")
      assert pr["conflict"]
    end

    test "a custom event reaches an Inbox subscriber" do
      install_rules("true", handler: "human")
      stub_request(:get, %r{#{@api}/issues/42/reactions}).to_return(json([]))
      PrBlockerMonitor.new(@channel).call
      execution = Collavre::Workflow::Execution.find_by!(rule_id: @subscriber.id)
      assert Collavre::CommentNotificationDelivery.exists?(workflow_execution_id: execution.id, recipient_id: users(:one).id)
    end

    test "requires a current authorization and skips incomplete polls" do
      install_rules("true")
      stub_request(:get, %r{#{@api}/issues/42/reactions}).to_return(json([]))
      stub_request(:get, check_runs_url("sha1")).to_return(status: 500)
      assert_no_difference -> { Collavre::Workflow::Execution.count } do
        PrBlockerMonitor.new(@channel).call
        stub_checks("sha1")
        @emitter.update!(data: @emitter.data.except("workflow_rule_authorization"))
        PrBlockerMonitor.new(@channel).call
      end
      assert_nil @channel.reload.config["pr_rule_matches"]
    end

    test "without transition pending and failing checks can each trigger the rule" do
      install_rules('pr.ci == "pending" or pr.ci == "failure"', transition: false)
      stub_request(:get, %r{#{@api}/issues/42/reactions}).to_return(json([]))
      assert_difference -> { Collavre::Workflow::Execution.where(rule_id: @subscriber.id).count }, 2 do
        stub_checks("sha1", runs: [ { status: "queued" } ])
        PrBlockerMonitor.new(@channel).call
        stub_checks("sha1", runs: [ failed_run(Time.current.iso8601) ])
        PrBlockerMonitor.new(@channel).call
      end
    end

    private

    def install_rules(expression, transition: true, transition_key: nil, handler: "none")
      user = users(:one)
      container = Collavre::Creative.create!(description: "Workflow", user: user)
      emitter = { "on" => "github_pr_checked", "handler" => { "type" => "emit" },
                  "when" => { "liquid" => expression }, "transition" => "false_to_true", "emits" => "github.mergeable" }
      subscriber = { "on" => "github.mergeable", "handler" => { "type" => handler } }
      emitter["transition_key"] = transition_key if transition_key
      emitter.delete("transition") unless transition
      @emitter, @subscriber = [ emitter, subscriber ].map do |payload|
        data = Collavre::Workflow::HookAuthorization.stamp({ "kind" => "workflow_rule", "workflow_rule" => payload }, user)
        rule = Collavre::Creative.create!(parent: container, description: "Rule", user: user, data: data)
        parsed, errors = Collavre::Workflow::Rule.parse(rule, validate_liquid: true)
        assert parsed, errors.inspect
        rule
      end
      @creative.update!(data: { "context_ids" => [ container.id ] })
    end

    def topic_comments
      @creative.comments.where(topic_id: @topic.id)
    end

    def deliver(event, payload)
      @channel.with_lock do
        @channel.deliver_event!(event: event, payload: payload.deep_stringify_keys)
      end
    end

    def stub_discussion(comments: [], inline: [], reviews: [])
      stub_request(:get, %r{#{@api}/issues/42/comments}).to_return(json(comments))
      stub_request(:get, %r{#{@api}/pulls/42/comments}).to_return(json(inline))
      stub_request(:get, %r{#{@api}/pulls/42/reviews}).to_return(json(reviews))
    end

    def stub_pr(mergeable:, head: "sha1", state: "open")
      stub_request(:get, "#{@api}/pulls/42")
        .to_return(json(state: state, mergeable: mergeable, base: { repo: { id: 123 }, ref: "main" }, head: { sha: head },
          title: "Update", body: "**Details**", user: { login: "dev" }, draft: false))
    end

    def stub_checks(sha, runs: [], statuses: [])
      stub_request(:get, check_runs_url(sha)).to_return(json(check_runs: runs))
      stub_request(:get, commit_status_url(sha)).to_return(json(statuses: statuses))
    end

    def check_runs_url(sha)
      /#{Regexp.escape("#{@api}/commits/#{sha}/check-runs")}/
    end

    def commit_status_url(sha)
      /#{Regexp.escape("#{@api}/commits/#{sha}/status")}/
    end

    def json(data)
      { body: data.to_json, headers: { "Content-Type" => "application/json" } }
    end

    def failed_run(completed_at)
      { id: 9, name: "Rails", status: "completed", conclusion: "timed_out", completed_at: completed_at }
    end
  end
end
