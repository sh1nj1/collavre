# frozen_string_literal: true

require_relative "../../test_helper"

module CollavreGithub
  class ChangeRequestProviderTest < ActiveSupport::TestCase
    PR_URL = "https://github.com/Owner/Repo/pull/77"

    setup do
      @user = users(:one)
      @creative = creatives(:tshirt)
      @topic = Collavre::Topic.create!(name: "T", creative: @creative, user: @user)
      Collavre::Current.user = @user
    end

    teardown do
      Collavre::Current.user = nil
    end

    def connect_github_account
      account = CollavreGithub::Account.create!(
        user: @user, github_uid: "12345", login: "testuser", name: "Test User", token: "test-token"
      )
      CollavreGithub::RepositoryLink.create!(
        creative: @creative, github_account: account, repository_full_name: "owner/repo", repository_id: 101
      )
      stub_github_repository("owner/repo", id: 101)
    end

    def stub_api(path, body)
      stub_request(:get, "https://api.github.com/repos/owner/repo/#{path}")
        .to_return(status: 200, body: body.to_json, headers: { "Content-Type" => "application/json" })
    end

    test "is registered with the core registry and claims GitHub pull request URLs" do
      provider, ref = Collavre::ChangeRequests::Registry.for_url(PR_URL)

      assert_equal :github, provider.key
      assert_equal "owner/repo", ref.repository
      assert_equal 77, ref.number
      assert_nil provider.ref_for("https://gitlab.com/owner/repo/-/merge_requests/1")
    end

    test "claims repositories linked in the topic's creative scope" do
      provider = ChangeRequestProvider.new
      assert_not provider.handles_repository?(@topic, "owner/repo")

      connect_github_account
      assert provider.handles_repository?(@topic, "Owner/Repo")
    end

    test "pr_details, pr_diff and pr_commits read through the verified account" do
      connect_github_account
      stub_api("pulls/77", { number: 77, title: "Add x", state: "open", merged: false, user: { login: "dev" } })
      stub_api("pulls/77/files?per_page=100", [ { filename: "x.rb", patch: "+x" } ])
      stub_api("pulls/77/commits?per_page=100", [ { commit: { message: "feat: add x" } } ])

      details = Collavre::Tools::PrDetailsService.new.call(topic_id: @topic.id, pr_url: PR_URL)
      assert_equal "Add x", details[:title]
      assert_equal "dev", details[:author]
      assert_equal "github", details[:provider]

      diff = Collavre::Tools::PrDiffService.new.call(topic_id: @topic.id, pr_url: PR_URL)
      assert_includes diff[:diff], "diff --git a/x.rb b/x.rb"

      commits = Collavre::Tools::PrCommitsService.new.call(topic_id: @topic.id, pr_url: PR_URL)
      assert_equal [ { index: 1, message: "feat: add x" } ], commits[:commits]
    end

    test "a missing pull request or diff is reported as an error" do
      connect_github_account
      stub_request(:get, "https://api.github.com/repos/owner/repo/pulls/77").to_return(status: 404)
      stub_request(:get, "https://api.github.com/repos/owner/repo/pulls/77/files?per_page=100").to_return(status: 404)

      provider, ref = Collavre::ChangeRequests::Registry.for_url(PR_URL)
      assert_equal "Pull request not found.", provider.details(topic: @topic, ref: ref)[:error]
      assert_equal "Could not fetch the pull request diff.", provider.diff(topic: @topic, ref: ref)[:error]

      I18n.with_locale(:ko) do
        assert_equal "풀 리퀘스트를 찾을 수 없습니다.", provider.details(topic: @topic, ref: ref)[:error]
        assert_equal "풀 리퀘스트 diff를 가져오지 못했습니다.", provider.diff(topic: @topic, ref: ref)[:error]
      end
    end

    test "reads are refused without a verified account for the repository" do
      result = Collavre::Tools::PrDetailsService.new.call(topic_id: @topic.id, pr_url: PR_URL)
      assert_includes result[:error], "No verified connected GitHub account"

      I18n.with_locale(:ko) do
        result = Collavre::Tools::PrDetailsService.new.call(topic_id: @topic.id, pr_url: PR_URL)
        assert_includes result[:error], "인증된 GitHub 연결 계정이 없습니다"
      end
    end

    test "pr_monitor and pr_state_set reach the GitHub services" do
      monitored = Collavre::Tools::PrMonitorService.new.call(topic_id: @topic.id, pr_url: PR_URL)
      assert monitored[:ok]
      assert_equal "owner/repo", monitored[:repo]
      channel = GithubPrChannel.find(monitored[:channel_ref].delete_prefix("ch_"))

      result = Collavre::Tools::PrStateSetService.new.call(topic_id: @topic.id, pr_url: PR_URL, state: "merged")
      assert_equal "merged", result[:pr_state]
      assert channel.reload.detached?
    end

    test "opening and merging point the caller at the collavre CLI" do
      connect_github_account

      created = Collavre::Tools::PrCreateService.new.call(
        topic_id: @topic.id, repository: "owner/repo", base: "main", head: "feat/x", title: "Add x"
      )
      assert_equal false, created[:ok]
      assert_includes created[:error], "collavre gh pr create"
      assert_includes created[:error], "pr_monitor"
      assert_equal 0, Collavre::ChangeRequest.count

      merged = Collavre::Tools::PrMergeService.new.call(topic_id: @topic.id, pr_url: PR_URL)
      assert_includes merged[:error], "collavre gh pr merge --squash"
    end

    test "other unsupported operations use the generic message" do
      assert_equal "The github provider does not support pr_details.",
        ChangeRequestProvider.new.unsupported_message(:details)
    end

    test "the command-line pointers are translated" do
      I18n.with_locale(:ko) do
        provider = ChangeRequestProvider.new
        assert_includes provider.unsupported_message(:create), "`collavre gh pr create`로 연 뒤 pr_monitor"
        assert_includes provider.unsupported_message(:merge), "`collavre gh pr merge --squash`를 사용"
      end
    end
  end
end
