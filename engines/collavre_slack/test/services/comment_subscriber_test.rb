require_relative "../test_helper"

module CollavreSlack
  class CommentSubscriberTest < ActiveSupport::TestCase
    setup do
      @owner = create_user(email: "owner@example.com", name: "Owner")
      @creative = create_creative(@owner)
      @slack_account = SlackAccount.create!(
        user: @owner,
        team_id: "T123",
        team_name: "Test Team",
        access_token: "xoxb-test-token"
      )
      @channel_link = SlackChannelLink.create!(
        creative: @creative,
        slack_account: @slack_account,
        channel_id: "C123",
        channel_name: "test-channel",
        created_by: @owner
      )
    end

    test "dispatches once on create and syncs edits and deletion from the original link" do
      deliveries = []
      dispatcher = Object.new
      dispatcher.define_singleton_method(:enqueue) { |**args| deliveries << args }
      SlackMessageDispatcher.stub(:new, dispatcher) do
        comment = @creative.comments.create!(user: @owner, content: "first")
        assert_equal [ comment ], deliveries.map { |delivery| delivery[:comment] }
        link = SlackCommentLink.create!(comment: comment, slack_channel_link: @channel_link, message_ts: "123.42")
        updates = []
        SlackMessageUpdateJob.stub(:perform_later, ->(**args) { updates << args }) do
          comment.update!(content: "edited")
          comment.touch
        end
        assert_equal [ { slack_comment_link_id: link.id, message: "[Owner] edited" } ], updates
        deletes = []
        SlackMessageDeleteJob.stub(:perform_later, ->(**args) { deletes << args }) do
          comment.destroy!
        end
        assert_equal [ { slack_channel_link_id: @channel_link.id, message_ts: "123.42" } ], deletes
      end
    end

    test "never sends private comments to the channel" do
      dispatcher = Object.new
      dispatcher.define_singleton_method(:enqueue) { |**| raise "private comment dispatched" }
      logged = []
      SlackMessageDispatcher.stub(:new, ->(**) { logged << :built; dispatcher }) do
        @creative.comments.create!(user: @owner, content: "secret", private: true)
      end

      assert_empty logged
    end
  end
end
