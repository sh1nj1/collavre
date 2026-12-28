# frozen_string_literal: true

require "test_helper"

module Collavre
  module Comments
    class InboxNoticesPageTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        @inbox = Creative.create!(description: "Inbox", user: @user, data: { "kind" => "inbox" })
        @chat = @inbox.topics.create!(name: "Conversation", user: @user)
        @message = @inbox.comments.create!(topic: @chat, user: @user, content: "Hello", skip_dispatch: true)
        # Posting recounts the badge, which must not create the topic either.
        assert_not @inbox.topics.exists?(name: Creative::SYSTEM_TOPIC_NAME)
      end

      test "reading notices never creates the System topic" do
        notices = InboxNoticesPage.new(@inbox, @user)

        assert_no_difference -> { Topic.count } do
          assert_equal 0, notices.unread_count
          assert_empty notices.page(nil)
          assert_empty notices.unread_ids([ @message ])
          notices.mark_read([ @message.id ])
          Comment.broadcast_badges(@inbox)
        end
        assert_not InboxNoticeRead.exists?(user_id: @user.id)
      end

      test "a comment without a topic is not a notice while the System topic is missing" do
        @message.update_columns(topic_id: nil)

        assert_equal 0, InboxNoticesPage.new(@inbox, @user).unread_count
      end

      test "a System topic created later is picked up" do
        notices = InboxNoticesPage.new(@inbox, @user)
        assert_equal 0, notices.unread_count

        @inbox.comments.create!(topic: @inbox.system_topic, content: "News", skip_default_user: true)

        assert_equal 1, notices.unread_count
      end
    end
  end
end
