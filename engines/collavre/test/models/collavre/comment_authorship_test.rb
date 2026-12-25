# frozen_string_literal: true

require "test_helper"

module Collavre
  class CommentAuthorshipTest < ActiveSupport::TestCase
    setup do
      @user, @agent = users(:one), users(:three)
      @creative = Creative.create!(user: @user, description: "Authorship")
      @task = Task.create!(name: "Turn", agent: users(:ai_bot), creative: @creative, status: "running")
    end

    test "a comment and its authorship are saved together or not at all" do
      assert_no_difference [ "Comment.count", "CommentAuthorship.count" ] do
        assert_raises(ActiveRecord::RecordInvalid) { post(source: "made_up") }
      end
      assert_equal [ "ai_merge", @agent.id, @task.id ], authorship_values(recorded.reload)
    end

    test "a comment has at most one authorship" do
      comment = recorded
      assert_raises(ActiveRecord::RecordNotUnique) { CommentAuthorship.create!(comment: comment, source: "cron") }
    end

    test "deleting the comment deletes the record" do
      comment = recorded
      comment.destroy!
      assert_not CommentAuthorship.exists?(comment_id: comment.id)
    end

    test "deleting the author or the task keeps the record without the reference" do
      comment = recorded
      @agent.destroy!
      @task.destroy!
      assert_equal [ "ai_merge", nil, nil ], authorship_values(comment.reload)
    end

    test "every source has a badge kind" do
      kinds = CommentAuthorship::SOURCES.index_with { |source| CommentAuthorship.new(source: source).kind }

      assert_equal %w[ai_merge mcp_user_token], kinds.select { |_, kind| kind == "delegated" }.keys
      assert_equal %w[cron], kinds.select { |_, kind| kind == "scheduled" }.keys
      assert_equal %w[workflow_start loop_continue loop_retry loop_verification_failed loop_auto_resume
                      loop_manual_resume loop_manual_restart pdd_start], kinds.select { |_, kind| kind == "automatic" }.keys
    end

    private

    def recorded
      post(source: "ai_merge", authored_by: @agent, source_task: @task)
    end

    def post(**attributes)
      @creative.comments.create!(user: @user, content: "Text", skip_dispatch: true,
        authorship: CommentAuthorship.new(**attributes))
    end
  end
end
