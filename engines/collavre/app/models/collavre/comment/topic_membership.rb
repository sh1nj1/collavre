# frozen_string_literal: true

module Collavre
  class Comment
    module TopicMembership
      extend ActiveSupport::Concern

      included do
        # Sub-topics started from this message. They outlive it as detached topics.
        has_many :anchored_topics, -> { reorder(:id) }, class_name: "Collavre::Topic",
                 foreign_key: :anchor_comment_id, dependent: :nullify, inverse_of: :anchor_comment

        # Ahead of quoting_comments' dependent destroy.
        before_destroy :release_quotes_from_other_topics, prepend: true
        before_destroy :lock_anchored_topics, prepend: true
        before_validation :assign_main_topic, on: :create
        before_validation :stamp_topic_assignment
        before_create :lock_matching_topic
        after_update :rehome_anchored_topics, if: -> { saved_change_to_topic_id? || saved_change_to_creative_id? }
      end

      private

      # Revisions lock the child topic before the request and source. Take
      # that lock before releasing quotes or clearing the selected version.
      def lock_anchored_topics
        Topic.unscoped.where(anchor_comment_id: id).order(:id).lock.pluck(:id)
      end

      # Messages quoting this one are deleted with it, but only within its own
      # topic. A sub-topic's question quotes the message it was started from
      # across topics; like the sub-topic, it outlives that message and keeps
      # the quoted text.
      def release_quotes_from_other_topics
        Comment.where(quoted_comment_id: id).where.not(topic_id: topic_id)
               .update_all(quoted_comment_id: nil) # rubocop:disable Rails/SkipsModelValidations
      end

      # Sub-topics started from this message follow it to its new topic. They
      # cannot follow it into another creative or into a sub-topic (one level
      # only), so there they are detached and become ordinary topics.
      def rehome_anchored_topics
        scope = Topic.unscoped.where(anchor_comment_id: id)
        detach = saved_change_to_creative_id? || topic.nil? || topic.sub_topic?
        scope = scope.where.not(id: topic_id) unless detach
        affected_ids = scope.pluck(:id)
        return if affected_ids.empty?

        changes = detach ? { parent_topic_id: nil, anchor_comment_id: nil } : { parent_topic_id: topic_id }
        scope.update_all(changes)
        ActiveRecord.after_all_transactions_commit do
          Topic.where(id: affected_ids).find_each do |affected|
            TopicsChannel.broadcast_to(affected.creative, action: "updated",
              topic: affected.slice(:id, :parent_topic_id))
          end
        end
      end

      def assign_main_topic
        return if topic_id.present?
        return unless creative

        fallback = user || Collavre.current_user || creative.user
        self.topic = creative.main_topic(fallback_user: fallback)
      end

      # Paging snapshots topic membership separately from comment ids. Content
      # edits leave this timestamp alone; topic changes advance it.
      def stamp_topic_assignment
        return unless will_save_change_to_topic_id? || topic_assigned_at.nil?

        self.topic_assigned_at = Time.current
      end

      # Notifications retain their resolved System object if DELETE wins before
      # insertion. Retry only this reserved destination; ordinary stale topics
      # must still fail. The lock is held by the enclosing comment transaction.
      def lock_destination_topic
        return Topic.where(id: topic_id).lock.first unless system_notification_destination?

        3.times do |attempt|
          locked = Topic.where(id: topic_id).lock("FOR KEY SHARE").first
          return locked if locked

          self.topic = creative.system_topic if attempt < 2
        end
        nil
      end

      def system_notification_destination?
        user_id.nil? && creative&.inbox? && topic&.creative_id == creative_id &&
          topic.name == Creative::SYSTEM_TOPIC_NAME
      end

      def lock_matching_topic
        locked_topic = lock_destination_topic
        return if locked_topic&.creative_id == creative_id

        errors.add(:topic, I18n.t("collavre.comments.invalid_topic"))
        throw :abort
      end
    end
  end
end
