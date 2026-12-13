# frozen_string_literal: true

require "test_helper"

module Collavre
  module Tools
    class PreviewDetachServiceTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @creative = creatives(:tshirt)
        @topic = Collavre::Topic.create!(name: "Preview T", creative: @creative, user: @user)
        Collavre::Current.user = @user
        @channel = Collavre::PreviewChannel.create!(
          topic_id: @topic.id,
          config: {
            "worktree_id" => "wt-1",
            "preview_url" => "http://localhost:4001",
            "preview_state" => "running"
          }
        )
      end

      teardown do
        Collavre::Current.user = nil
      end

      test "flips preview_state to stopped and detaches the channel" do
        result = PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        assert result[:ok]
        assert_equal :stopped, result[:status]
        @channel.reload
        assert_equal "stopped", @channel.preview_state
        assert_predicate @channel, :detached?
      end

      test "keeps the chip visible (not dismissed) so users see the final state" do
        # The PR-channel pattern: post-close chip stays under not_dismissed
        # until the user explicitly hits X. Preview must match so a freshly
        # stopped preview is not silently hidden.
        PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        assert_nil @channel.reload.dismissed_at
        assert_includes @topic.channels.not_dismissed.pluck(:id), @channel.id
      end

      test "idempotent on an already stopped+detached channel" do
        PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        result = PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        assert_equal :noop, result[:status]
      end

      test "noop when no channel exists for the worktree" do
        result = PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-missing")
        assert result[:ok]
        assert_equal :noop, result[:status]
      end

      def share_with!(user, permission)
        Collavre::CreativeShare.create!(creative: @creative.effective_origin, user: user,
                                        permission: permission, shared_by: @user)
      end

      def record_attacher!(user)
        @channel.update!(config: @channel.config.merge("attached_by_user_id" => user.id))
      end

      test "a feedback user can stop a chip they attached" do
        member = users(:two)
        share_with!(member, :feedback)
        record_attacher!(member)
        Collavre::Current.user = member

        result = PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        assert_equal :stopped, result[:status]
        assert_equal "stopped", @channel.reload.preview_state
      end

      test "a feedback user cannot stop a chip someone else attached" do
        member = users(:two)
        share_with!(member, :feedback)
        record_attacher!(@user)
        Collavre::Current.user = member

        error = assert_raises(Collavre::Tools::PermissionDeniedError) do
          PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        end
        assert_match(/attached by another user/, error.message)
        assert_equal "running", @channel.reload.preview_state
        assert_predicate @channel, :active?
      end

      test "the denial message is localized and keeps the worktree and topic ids" do
        member = users(:two)
        share_with!(member, :feedback)
        record_attacher!(@user)
        Collavre::Current.user = member

        error = I18n.with_locale(:ko) do
          assert_raises(Collavre::Tools::PermissionDeniedError) do
            PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
          end
        end
        assert_equal I18n.t("collavre.tools.preview_chip.errors.not_attacher",
                            locale: :ko, worktree_id: "wt-1", topic_id: @topic.id), error.message
        assert_includes error.message, "wt-1"
        assert_includes error.message, @topic.id.to_s
        assert_match(/쓰기 권한/, error.message)
      end

      test "a feedback user cannot stop a chip with no recorded attacher" do
        member = users(:two)
        share_with!(member, :feedback)
        Collavre::Current.user = member

        assert_raises(Collavre::Tools::PermissionDeniedError) do
          PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        end
        assert_equal "running", @channel.reload.preview_state
      end

      test "a write user can stop a chip someone else attached" do
        member = users(:two)
        share_with!(member, :write)
        record_attacher!(@user)
        Collavre::Current.user = member

        result = PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        assert_equal :stopped, result[:status]
      end

      test "a feedback user gets noop for a missing worktree" do
        member = users(:two)
        share_with!(member, :feedback)
        Collavre::Current.user = member

        result = PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-missing")
        assert_equal :noop, result[:status]
      end

      test "the attacher loses the chip once their feedback share is gone" do
        member = users(:two)
        record_attacher!(member)
        Collavre::Current.user = member

        assert_raises(Collavre::Tools::PermissionDeniedError) do
          PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        end
        assert_equal "running", @channel.reload.preview_state
      end

      test "denies detach when current user has no permission on the topic" do
        outsider = users(:two)
        Collavre::Current.user = outsider

        assert_raises(Collavre::Tools::PermissionDeniedError) do
          PreviewDetachService.new.call(topic_id: @topic.id, worktree_id: "wt-1")
        end
        assert_equal "running", @channel.reload.preview_state
      end
    end
  end
end
