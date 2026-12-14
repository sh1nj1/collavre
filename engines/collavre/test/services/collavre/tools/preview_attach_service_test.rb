# frozen_string_literal: true

require "test_helper"

module Collavre
  module Tools
    class PreviewAttachServiceTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @creative = creatives(:tshirt)
        @topic = Collavre::Topic.create!(name: "Preview T", creative: @creative, user: @user)
        Collavre::Current.user = @user
      end

      teardown do
        Collavre::Current.user = nil
      end

      test "creates a PreviewChannel for the topic and seeds chip label/link" do
        result = PreviewAttachService.new.call(
          topic_id: @topic.id,
          preview_url: "http://localhost:4001",
          worktree_id: "wt-1"
        )
        assert result[:ok]
        assert_equal :created, result[:status]
        channel = Collavre::PreviewChannel.find(result[:channel_id])
        assert_equal @topic.id, channel.topic_id
        assert_equal "wt-1", channel.worktree_id
        assert_equal "http://localhost:4001", channel.preview_url
        # Announcement caches latest_label/latest_link so chip is clickable
        # immediately, mirroring the PR-channel first-attach behavior.
        assert_equal "http://localhost:4001", channel.latest_link
      end

      test "first attach injects exactly one announcement comment" do
        assert_difference -> { @creative.comments.count }, 1 do
          PreviewAttachService.new.call(
            topic_id: @topic.id,
            preview_url: "http://localhost:4001",
            worktree_id: "wt-1"
          )
        end
      end

      test "the announcement only confirms the attach, so routing may leave it unanswered" do
        payloads = []
        capture = ->(_event, payload, **) { payloads << payload and [] }
        Collavre::SystemEvents::Dispatcher.stub(:dispatch, capture) do
          PreviewAttachService.new.call(topic_id: @topic.id, preview_url: "http://localhost:4001", worktree_id: "wt-1")
        end

        assert_equal [ false ], payloads.map { |payload| payload[:comment].key?(:always_route) }
      end

      test "idempotent: same (topic, worktree_id) does not duplicate channel or re-announce" do
        2.times do
          PreviewAttachService.new.call(
            topic_id: @topic.id,
            preview_url: "http://localhost:4001",
            worktree_id: "wt-1"
          )
        end
        assert_equal 1, Collavre::PreviewChannel.where(topic_id: @topic.id).count

        assert_no_difference -> { @creative.comments.count } do
          PreviewAttachService.new.call(
            topic_id: @topic.id,
            preview_url: "http://localhost:4001",
            worktree_id: "wt-1"
          )
        end
      end

      test "different worktree_id on same topic creates a separate chip" do
        PreviewAttachService.new.call(
          topic_id: @topic.id,
          preview_url: "http://localhost:4001",
          worktree_id: "wt-1"
        )
        PreviewAttachService.new.call(
          topic_id: @topic.id,
          preview_url: "http://localhost:4002",
          worktree_id: "wt-2"
        )
        assert_equal 2, Collavre::PreviewChannel.where(topic_id: @topic.id).count
      end

      test "reactivates a stopped+detached channel, refreshes URL, and re-announces" do
        existing = Collavre::PreviewChannel.create!(
          topic_id: @topic.id,
          config: {
            "worktree_id" => "wt-1",
            "preview_url" => "http://localhost:4001",
            "preview_state" => "stopped"
          },
          state: :detached,
          dismissed_at: 1.hour.ago
        )

        assert_difference -> { @creative.comments.count }, 1 do
          PreviewAttachService.new.call(
            topic_id: @topic.id,
            # Port changed after restart — reattach must adopt the new URL,
            # otherwise the chip link points at a dead server.
            preview_url: "http://localhost:4099",
            worktree_id: "wt-1"
          )
        end

        existing.reload
        assert_predicate existing, :active?
        assert_nil existing.dismissed_at
        assert_equal "running", existing.preview_state
        assert_equal "http://localhost:4099", existing.preview_url
      end

      def share_with!(user, permission)
        Collavre::CreativeShare.create!(creative: @creative.effective_origin, user: user,
                                        permission: permission, shared_by: @user)
      end

      def attach_as(user, url: "http://localhost:4001", label: nil)
        Collavre::Current.user = user
        PreviewAttachService.new.call(topic_id: @topic.id, preview_url: url, worktree_id: "wt-1", label: label)
      end

      test "records the attaching user on the chip" do
        result = attach_as(@user)
        assert_equal @user.id, Collavre::PreviewChannel.find(result[:channel_id]).attached_by_user_id
      end

      test "a feedback user can attach a new chip" do
        member = users(:two)
        share_with!(member, :feedback)

        result = attach_as(member)
        assert_equal :created, result[:status]
        assert_equal member.id, Collavre::PreviewChannel.find(result[:channel_id]).attached_by_user_id
      end

      test "a read-only user cannot attach a chip" do
        member = users(:two)
        share_with!(member, :read)

        assert_raises(Collavre::Tools::PermissionDeniedError) { attach_as(member) }
        assert_equal 0, Collavre::PreviewChannel.where(topic_id: @topic.id).count
      end

      test "a feedback user can re-attach their own chip, active or stopped" do
        member = users(:two)
        share_with!(member, :feedback)
        attach_as(member)

        assert_equal :noop, attach_as(member, url: "http://localhost:4002")[:status]
        channel = Collavre::PreviewChannel.find_by!(topic_id: @topic.id)
        assert_equal "http://localhost:4002", channel.preview_url

        PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        assert_equal :reactivated, attach_as(member, url: "http://localhost:4003")[:status]
        assert_equal "http://localhost:4003", channel.reload.preview_url
        assert_equal member.id, channel.attached_by_user_id
      end

      test "a feedback user cannot overwrite an active chip someone else attached" do
        attach_as(@user, label: "Owner preview")
        member = users(:two)
        share_with!(member, :feedback)

        error = assert_raises(Collavre::Tools::PermissionDeniedError) do
          attach_as(member, url: "http://evil.example", label: "Hijacked")
        end
        assert_match(/attached by another user/, error.message)

        channel = Collavre::PreviewChannel.find_by!(topic_id: @topic.id)
        assert_equal "http://localhost:4001", channel.preview_url
        assert_equal "http://localhost:4001", channel.latest_link
        assert_equal "Owner preview", channel.default_label
        assert_equal @user.id, channel.attached_by_user_id
      end

      test "a feedback user cannot reactivate a stopped chip someone else attached" do
        attach_as(@user)
        PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        member = users(:two)
        share_with!(member, :feedback)

        assert_no_difference -> { @creative.comments.count } do
          assert_raises(Collavre::Tools::PermissionDeniedError) do
            attach_as(member, url: "http://evil.example")
          end
        end

        channel = Collavre::PreviewChannel.find_by!(topic_id: @topic.id)
        assert_predicate channel, :detached?
        assert_equal "stopped", channel.preview_state
        assert_equal "http://localhost:4001", channel.preview_url
      end

      test "a write user can re-attach someone else's chip without taking it over" do
        attach_as(@user)
        member = users(:two)
        share_with!(member, :write)

        assert_equal :noop, attach_as(member, url: "http://localhost:4002")[:status]
        channel = Collavre::PreviewChannel.find_by!(topic_id: @topic.id)
        assert_equal "http://localhost:4002", channel.preview_url
        assert_equal @user.id, channel.attached_by_user_id
      end

      test "a chip with no recorded attacher needs write and is adopted on re-attach" do
        legacy = Collavre::PreviewChannel.create!(
          topic_id: @topic.id,
          config: { "worktree_id" => "wt-1", "preview_url" => "http://localhost:4001", "preview_state" => "running" }
        )
        feedback_member = users(:two)
        share_with!(feedback_member, :feedback)
        assert_raises(Collavre::Tools::PermissionDeniedError) { attach_as(feedback_member) }
        assert_nil legacy.reload.attached_by_user_id

        attach_as(@user, url: "http://localhost:4002")
        assert_equal @user.id, legacy.reload.attached_by_user_id
      end

      test "denies attach when current user has no permission on the topic creative" do
        outsider = users(:two)
        Collavre::Current.user = outsider

        assert_raises(Collavre::Tools::PermissionDeniedError) do
          PreviewAttachService.new.call(
            topic_id: @topic.id,
            preview_url: "http://localhost:4001",
            worktree_id: "wt-1"
          )
        end
        assert_equal 0, Collavre::PreviewChannel.where(topic_id: @topic.id).count
      end

      test "rejects javascript: URL schemes to prevent chip-link XSS" do
        assert_raises(ArgumentError) do
          PreviewAttachService.new.call(
            topic_id: @topic.id,
            preview_url: "javascript:alert(1)",
            worktree_id: "wt-1"
          )
        end
        assert_equal 0, Collavre::PreviewChannel.where(topic_id: @topic.id).count
      end

      test "rejects data: URL schemes" do
        assert_raises(ArgumentError) do
          PreviewAttachService.new.call(
            topic_id: @topic.id,
            preview_url: "data:text/html,<script>alert(1)</script>",
            worktree_id: "wt-1"
          )
        end
      end

      test "rejects malformed URLs" do
        assert_raises(ArgumentError) do
          PreviewAttachService.new.call(
            topic_id: @topic.id,
            preview_url: "not a url at all",
            worktree_id: "wt-1"
          )
        end
      end

      test "accepts https preview URLs (e.g. tunneled dev servers)" do
        result = PreviewAttachService.new.call(
          topic_id: @topic.id,
          preview_url: "https://wt1.preview.example.com",
          worktree_id: "wt-1"
        )
        assert result[:ok]
        assert_equal :created, result[:status]
      end

      test "refreshes preview_url on noop reattach so port changes don't leave dead chip links" do
        PreviewAttachService.new.call(
          topic_id: @topic.id,
          preview_url: "http://localhost:4001",
          worktree_id: "wt-1"
        )

        # Same worktree, fresh URL — server restarted on a new port while the
        # chip is still active. Must update config silently (no announcement).
        assert_no_difference -> { @creative.comments.count } do
          result = PreviewAttachService.new.call(
            topic_id: @topic.id,
            preview_url: "http://localhost:4099",
            worktree_id: "wt-1"
          )
          assert_equal :noop, result[:status]
        end

        channel = Collavre::PreviewChannel.where(topic_id: @topic.id).first
        assert_equal "http://localhost:4099", channel.preview_url
        # Chip partial renders latest_link.presence || default_link, so refreshing
        # config alone is not enough — the cached field must also update or the
        # chip keeps pointing at the dead port.
        assert_equal "http://localhost:4099", channel.latest_link
      end

      test "updates label on noop reattach when caller supplies a new label" do
        PreviewAttachService.new.call(
          topic_id: @topic.id,
          preview_url: "http://localhost:4001",
          worktree_id: "wt-1",
          label: "Preview #1"
        )

        PreviewAttachService.new.call(
          topic_id: @topic.id,
          preview_url: "http://localhost:4001",
          worktree_id: "wt-1",
          label: "Preview #1 (renamed)"
        )

        channel = Collavre::PreviewChannel.where(topic_id: @topic.id).first
        assert_equal "Preview #1 (renamed)", channel.default_label
        # Cached chip label must follow the renamed config, not the original
        # announcement value seeded by record_event!.
        assert_equal "Preview #1 (renamed)", channel.latest_label
      end

      test "custom label is persisted and surfaces in the chip" do
        result = PreviewAttachService.new.call(
          topic_id: @topic.id,
          preview_url: "http://localhost:4001",
          worktree_id: "wt-1",
          label: "Preview #42"
        )
        channel = Collavre::PreviewChannel.find(result[:channel_id])
        assert_equal "Preview #42", channel.default_label
      end
    end
  end
end
