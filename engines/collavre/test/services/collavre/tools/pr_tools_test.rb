# frozen_string_literal: true

require "test_helper"

module Collavre
  module Tools
    class PrToolsTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @creative = creatives(:tshirt)
        @topic = Collavre::Topic.create!(name: "PR T", creative: @creative, user: @user)
        Collavre::Current.user = @user
      end

      teardown do
        Collavre::Current.user = nil
      end

      def open_pr(**overrides)
        PrCreateService.new.call(
          topic_id: @topic.id, repository: "widgets", base: "main", head: "feat/x", title: "Add x",
          body: "Why", diff: "diff --git a/x b/x\n+x", commits: [ "feat: add x", "fix: typo" ], **overrides
        )
      end

      def outsider
        Collavre::User.create!(email: "outsider-pr@example.com", name: "Outsider", password: TEST_PASSWORD)
      end

      test "pr_create records a local pull request and follows it in the topic" do
        result = nil
        assert_difference -> { @creative.comments.count }, 1 do
          result = open_pr
        end

        assert result[:ok]
        assert_equal "created", result[:status]
        assert_equal "local", result[:provider]
        assert_equal "open", result[:pr_state]
        record = Collavre::ChangeRequest.find(result[:number])
        assert_equal "/change_requests/#{record.id}", result[:pr_url]
        assert_equal @user, record.author
        channel = Collavre::LocalPrChannel.find(result[:channel_ref].delete_prefix("ch_"))
        assert_equal @topic.id, channel.topic_id
        assert_equal "open", channel.badge_state
        assert_equal result[:pr_url], channel.default_link
        assert_equal "PR ##{record.id}", channel.default_label
        assert_equal I18n.t("collavre.channel.pr.badge.open"), channel.badge_title
      end

      test "pr_create for the same open head branch updates instead of opening another" do
        first = open_pr
        assert_no_difference -> { Collavre::ChangeRequest.count } do
          assert_no_difference -> { @creative.comments.count } do
            second = open_pr(title: "Add x, revised", diff: "new diff")
            assert_equal "updated", second[:status]
            assert_equal first[:number], second[:number]
          end
        end
        assert_equal "new diff", Collavre::ChangeRequest.find(first[:number]).diff
      end

      test "pr_create opens a new pull request once the earlier one is merged" do
        first = open_pr
        PrMergeService.new.call(topic_id: @topic.id, pr_url: first[:pr_url])
        assert_not_equal first[:number], open_pr[:number]
      end

      test "pr_create reports an invalid pull request as an error result" do
        result = open_pr(head: "main")
        assert_equal false, result[:ok]
        assert_match(/Head branch/i, result[:error])
      end

      test "pr_create requires feedback permission on the topic" do
        Collavre::Current.user = outsider
        assert_raises(Collavre::Tools::PermissionDeniedError) { open_pr }
      end

      test "pr_details, pr_diff and pr_commits read the uploaded snapshot" do
        url = open_pr[:pr_url]

        details = PrDetailsService.new.call(topic_id: @topic.id, pr_url: url)
        assert_equal "Add x", details[:title]
        assert_equal "Why", details[:body]
        assert_equal "main", details[:base_branch]
        assert_equal "feat/x", details[:head_branch]
        assert_equal @user.name, details[:author]
        assert_equal false, details[:merged]

        diff = PrDiffService.new.call(topic_id: @topic.id, pr_url: url)
        assert_equal "diff --git a/x b/x\n+x", diff[:diff]
        assert_equal false, diff[:truncated]

        truncated = PrDiffService.new.call(topic_id: @topic.id, pr_url: url, max_length: 4)
        assert truncated[:truncated]
        assert truncated[:diff].start_with?("diff\n...")

        commits = PrCommitsService.new.call(topic_id: @topic.id, pr_url: url)
        assert_equal 2, commits[:count]
        assert_equal({ index: 1, message: "feat: add x" }, commits[:commits].first)
      end

      test "pr_create lets the author or a writer refresh a pull request, not another contributor" do
        created = open_pr
        record = Collavre::ChangeRequest.find(created[:number])
        contributor = outsider
        Collavre::CreativeShare.create!(creative: @creative, user: contributor, permission: :feedback)

        Collavre::Current.user = contributor
        assert_raises(Collavre::Tools::PermissionDeniedError) { open_pr(title: "Hijacked", diff: "other diff") }
        assert_equal "Add x", record.reload.title
        assert_equal "diff --git a/x b/x\n+x", record.diff

        Collavre::CreativeShare.find_by(creative: @creative, user: contributor).update!(permission: :write)
        assert_equal "updated", open_pr(title: "Edited by a writer")[:status]
        assert_equal "Edited by a writer", record.reload.title
        assert_equal @user, record.author
      end

      test "pr_state_set to the state a merged pull request is already in keeps the merge record" do
        created = open_pr
        PrMergeService.new.call(topic_id: @topic.id, pr_url: created[:pr_url], merge_commit_sha: "abc123")
        record = Collavre::ChangeRequest.find(created[:number])
        merged_at = record.merged_at
        writer = outsider
        Collavre::CreativeShare.create!(creative: @creative, user: writer, permission: :write)
        chip = record.channels.first
        chip.update!(pr_state: "open")

        Collavre::Current.user = writer
        travel 1.hour do
          result = PrStateSetService.new.call(topic_id: @topic.id, pr_url: created[:pr_url], state: "merged")
          assert result[:ok]
        end

        record.reload
        assert_equal "abc123", record.merge_commit_sha
        assert_equal @user, record.merged_by
        assert_equal merged_at, record.merged_at
        assert_equal "merged", chip.reload.pr_state
      end

      test "pull request errors follow the caller's locale" do
        url = open_pr(diff: nil)[:pr_url]
        PrMergeService.new.call(topic_id: @topic.id, pr_url: url)

        I18n.with_locale(:ko) do
          assert_equal I18n.t("collavre.change_requests.errors.no_diff", locale: :ko),
            PrDiffService.new.call(topic_id: @topic.id, pr_url: url)[:error]
          merged_again = PrMergeService.new.call(topic_id: @topic.id, pr_url: url)[:error]
          assert_includes merged_again, "열려 있지 않습니다"
          assert_includes merged_again, I18n.t("collavre.channel.pr.badge.merged", locale: :ko)
        end
      end

      test "pr_diff says so when no diff was uploaded" do
        url = open_pr(diff: nil)[:pr_url]
        assert_match(/No diff/, PrDiffService.new.call(topic_id: @topic.id, pr_url: url)[:error])
      end

      test "an absolute URL to the pull request page is accepted" do
        url = "https://collavre.example.com#{open_pr[:pr_url]}"
        assert_equal "Add x", PrDetailsService.new.call(topic_id: @topic.id, pr_url: url)[:title]
      end

      test "a URL no provider recognizes is rejected" do
        error = assert_raises(ArgumentError) do
          PrDetailsService.new.call(topic_id: @topic.id, pr_url: "https://example.com/nope")
        end
        assert_includes error.message, "Invalid PR URL"
      end

      test "a local pull request is hidden from a topic whose user cannot read its creative" do
        url = open_pr[:pr_url]
        stranger = outsider
        own = Collavre::Creative.create!(user: stranger, description: "Mine")
        topic = Collavre::Topic.create!(name: "Mine", creative: own, user: stranger)
        Collavre::Current.user = stranger

        assert_raises(Collavre::Tools::PermissionDeniedError) do
          PrDetailsService.new.call(topic_id: topic.id, pr_url: url)
        end
      end

      test "a reader of the pull request's creative cannot merge or close it from their own topic" do
        url = open_pr[:pr_url]
        reader = outsider
        Collavre::CreativeShare.create!(creative: @creative, user: reader, permission: :read)
        own = Collavre::Creative.create!(user: reader, description: "Mine")
        topic = Collavre::Topic.create!(name: "Mine", creative: own, user: reader)
        Collavre::Current.user = reader

        assert_equal "Add x", PrDetailsService.new.call(topic_id: topic.id, pr_url: url)[:title]
        assert_raises(Collavre::Tools::PermissionDeniedError) do
          PrMergeService.new.call(topic_id: topic.id, pr_url: url)
        end
        assert_raises(Collavre::Tools::PermissionDeniedError) do
          PrStateSetService.new.call(topic_id: topic.id, pr_url: url, state: "closed_without_merge")
        end
        assert Collavre::ChangeRequest.find_by(repository: "widgets").open?
      end

      test "pr_merge records the merge, posts the closing message and detaches the chip" do
        created = open_pr
        result = nil
        assert_difference -> { @creative.comments.count }, 1 do
          result = PrMergeService.new.call(topic_id: @topic.id, pr_url: created[:pr_url], merge_commit_sha: "abc123")
        end

        assert result[:ok]
        assert_equal "merged", result[:pr_state]
        record = Collavre::ChangeRequest.find(created[:number])
        assert_equal "abc123", record.merge_commit_sha
        assert_equal @user, record.merged_by
        assert record.merged_at
        channel = record.channels.first
        assert channel.detached?
        assert_equal "merged", channel.pr_state
        assert PrDetailsService.new.call(topic_id: @topic.id, pr_url: created[:pr_url])[:merged]
      end

      test "pr_merge refuses a pull request that is not open" do
        url = open_pr[:pr_url]
        PrMergeService.new.call(topic_id: @topic.id, pr_url: url)
        result = PrMergeService.new.call(topic_id: @topic.id, pr_url: url)
        assert_equal false, result[:ok]
        assert_match(/not open/, result[:error])
      end

      test "pr_monitor follows an open local pull request from a second topic" do
        url = open_pr[:pr_url]
        other = Collavre::Topic.create!(name: "Other", creative: @creative, user: @user)

        result = PrMonitorService.new.call(topic_id: other.id, pr_url: url)
        assert result[:ok]
        assert_equal other.id, result[:topic][:id]
        assert Collavre::LocalPrChannel.find(result[:channel_ref].delete_prefix("ch_")).active?

        again = PrMonitorService.new.call(topic_id: other.id, pr_url: url)
        assert_equal result[:channel_ref], again[:channel_ref]
      end

      test "pr_monitor registers a merged local pull request detached and silent" do
        url = open_pr[:pr_url]
        PrMergeService.new.call(topic_id: @topic.id, pr_url: url)
        other = Collavre::Topic.create!(name: "Other", creative: @creative, user: @user)

        assert_no_difference -> { @creative.comments.count } do
          result = PrMonitorService.new.call(topic_id: other.id, pr_url: url)
          channel = Collavre::LocalPrChannel.find(result[:channel_ref].delete_prefix("ch_"))
          assert channel.detached?
          assert_equal "merged", channel.pr_state
        end
      end

      test "pr_monitor on a dismissed chip brings it back in the pull request's state" do
        created = open_pr
        record = Collavre::ChangeRequest.find(created[:number])
        chip = record.channels.first
        chip.dismiss!
        record.transition_to!("merged")
        assert_equal "open", chip.reload.pr_state

        PrMonitorService.new.call(topic_id: @topic.id, pr_url: created[:pr_url])
        chip.reload
        assert_not chip.dismissed?
        assert chip.detached?
        assert_equal "merged", chip.pr_state
      end

      test "a state change compares against the stored state, not a stale copy" do
        created = open_pr
        stale = Collavre::ChangeRequest.find(created[:number])
        Collavre::ChangeRequest.find(created[:number]).transition_to!("closed_without_merge")
        assert_equal "open", stale.state

        stale.transition_to!("open")
        assert_equal "open", stale.reload.state
        assert_nil stale.closed_at
        assert stale.channels.first.active?
      end

      test "following a pull request uses the stored state, not a stale copy" do
        created = open_pr
        stale = Collavre::ChangeRequest.find(created[:number])
        Collavre::ChangeRequest.find(created[:number]).transition_to!("merged")
        assert_equal "open", stale.state
        other = Collavre::Topic.create!(name: "Other", creative: @creative, user: @user)

        channel = nil
        assert_no_difference -> { @creative.comments.count } do
          channel = Collavre::ChangeRequests::LocalProvider.new.send(:attach, other, stale)
        end
        assert_equal "merged", channel.pr_state
        assert channel.detached?
      end

      test "pr_state_set reports the stored previous state and pr_merge refuses a closed pull request" do
        created = open_pr
        record = Collavre::ChangeRequest.find(created[:number])
        record.transition_to!("closed_without_merge")

        refused = PrMergeService.new.call(topic_id: @topic.id, pr_url: created[:pr_url])
        assert_equal false, refused[:ok]
        assert_equal "closed_without_merge", record.reload.state

        synced = PrStateSetService.new.call(topic_id: @topic.id, pr_url: created[:pr_url])
        assert_equal "closed_without_merge", synced[:previous_state]
        assert_equal "local", synced[:state_source]
      end

      test "pr_state_set closes and reopens a local pull request" do
        created = open_pr
        record = Collavre::ChangeRequest.find(created[:number])

        closed = PrStateSetService.new.call(topic_id: @topic.id, pr_url: created[:pr_url], state: "closed_without_merge")
        assert_equal "open", closed[:previous_state]
        assert_equal "explicit", closed[:state_source]
        assert record.reload.closed_at
        assert record.channels.first.detached?

        reopened = PrStateSetService.new.call(topic_id: @topic.id, pr_url: created[:pr_url], state: "open")
        assert_equal "open", reopened[:pr_state]
        assert_nil record.reload.closed_at
        assert record.channels.first.active?

        merged = PrStateSetService.new.call(topic_id: @topic.id, pr_url: created[:pr_url], state: "merged")
        assert_equal "merged", merged[:pr_state]
        assert_equal @user, record.reload.merged_by
      end

      test "pr_state_set without a state brings a stale chip in line with the record" do
        created = open_pr
        record = Collavre::ChangeRequest.find(created[:number])
        record.update!(state: "merged")

        result = PrStateSetService.new.call(topic_id: @topic.id, pr_url: created[:pr_url])
        assert_equal "local", result[:state_source]
        assert_equal "merged", record.channels.first.pr_state
      end

      test "pr_state_set rejects a state outside PR_STATES" do
        url = open_pr[:pr_url]
        error = assert_raises(ArgumentError) do
          PrStateSetService.new.call(topic_id: @topic.id, pr_url: url, state: "merged_")
        end
        assert_includes error.message, "merged_"
      end

      test "an unknown local pull request number is not found" do
        assert_raises(ActiveRecord::RecordNotFound) do
          PrDetailsService.new.call(topic_id: @topic.id, pr_url: "/change_requests/0")
        end
      end

      test "the tools are registered under their pr_ names" do
        names = [ PrCreateService, PrDetailsService, PrDiffService, PrCommitsService,
                  PrMergeService, PrMonitorService, PrStateSetService ].map { |tool| tool.tool_metadata[:name] }
        assert_equal %w[pr_create pr_details pr_diff pr_commits pr_merge pr_monitor pr_state_set], names

        state_param = PrStateSetService.tool_metadata[:params].find { |p| p[:name] == :state }
        assert_equal false, state_param[:required]
        assert_equal Collavre::ChangeRequestChannel::PR_STATES, state_param[:enum]
      end
    end
  end
end
