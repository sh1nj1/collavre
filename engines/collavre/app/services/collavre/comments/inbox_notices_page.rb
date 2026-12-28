# frozen_string_literal: true

module Collavre
  module Comments
    # Only ordinary System messages contribute to the unread dot. Requests
    # have their own lifecycle even after being snoozed or resolved.
    class InboxNoticesPage
      def initialize(inbox, user)
        @inbox = inbox
        @user = user
      end

      # Looked up rather than created: counting the badge must not add a topic.
      def topic_id
        @topic_id ||= @inbox.topics.where(name: Creative::SYSTEM_TOPIC_NAME).pick(:id)
      end

      def watermark
        @watermark ||= begin
          pointers = CommentReadPointer.where(creative: @inbox, user: @user, topic_id: [ nil, topic_id ])
                                       .pluck(:topic_id, :last_read_comment_id).to_h
          pointers.fetch(topic_id) { pointers[nil] }.to_i
        end
      end

      def unread_count
        unread.count
      end

      def unread_ids(rows)
        unread.where(id: rows.map(&:id)).pluck(:id).to_set
      end

      def mark_read(ids)
        entries = unread.where(id: ids).pluck(:id).map { |id| { user_id: @user.id, comment_id: id } }
        InboxNoticeRead.insert_all(entries) if entries.any?
      end

      def unread
        scope.where(id: (watermark + 1)..).where.not(id: InboxNoticeRead.where(user_id: @user.id).select(:comment_id))
      end

      def page(before)
        rows = scope
        rows = rows.where(id: ...before.to_i) if before.present?
        rows.reorder(id: :desc).with_attached_images
            .preload(:topic, :creative, :quoted_comment, :inbox_reply, :anchored_topics, :comment_reactions,
                     :comment_versions, :snapshot_as_result, :task, authorship: :authored_by, user: { avatar_attachment: :blob })
            .limit(ListResponse::LIMIT + 1).to_a
      end

      private

      def scope
        return @inbox.comments.none unless topic_id

        requests = InboxAttention.for_recipient(@user).select(:inbox_comment_id)
        @inbox.comments.visible_to(@user).where(topic_id: topic_id).where.not(id: requests)
      end
    end
  end
end
