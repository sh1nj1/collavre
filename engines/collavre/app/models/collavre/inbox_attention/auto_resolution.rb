# frozen_string_literal: true

module Collavre
  class InboxAttention < ApplicationRecord
    # An attention follows the state of what it points at: it is done once the
    # approval is decided, once the recipient answers where the request was made,
    # or once the requested access is granted. Reading it changes nothing.
    module AutoResolution
      extend ActiveSupport::Concern

      class_methods do
        def resolve_for_decision(source_comment)
          via = source_comment.attention_decision
          unresolved.where(kind: "approval", source_comment_id: source_comment.id).find_each do |attention|
            attention.resolve!(via: via)
          end
        end

        # The recipient wrote in the topic the request came from: questions,
        # reviews and handoffs raised there before this reply are answered.
        # A private note is not an answer: the asker never sees it.
        def resolve_for_reply(reply)
          return unless reply.user_id && reply.creative_id && !reply.private?

          unresolved
            .where(recipient_id: reply.user_id, kind: REPLY_KINDS)
            .where(source_creative_id: reply.creative_id, source_topic_id: reply.topic_id)
            .where("source_comment_id < ? OR (source_comment_id IS NULL AND kind = 'handoff')", reply.id)
            .find_each { |attention| attention.resolve!(via: "replied") }
        end

        # The owner granted the user who asked at least the access they asked for.
        def resolve_for_share(share)
          return unless share.user_id && share.creative_id

          unresolved
            .where(kind: "review", source_comment_id: nil, actor_id: share.user_id, source_creative_id: share.creative_id)
            .where.not(requested_permission: nil)
            .find_each { |attention| attention.resolve!(via: "granted") if attention.satisfied_by?(share) }
        end
      end

      def satisfied_by?(share)
        ranks = CreativeShare.permissions
        ranks.fetch(share.permission) >= ranks.fetch(requested_permission)
      end

      # Notifications are delivered by a job, so the decision or the answer can
      # be there before the attention is. Settle it at once in that case rather
      # than wait for an event that already happened.
      def reconcile!
        return if done? || source_comment.nil?

        if kind == "approval"
          resolve!(via: source_comment.attention_decision) if source_comment.action_executed_at.present?
        elsif answered?
          resolve!(via: "replied")
        end
      end

      private

      def answered?
        Comment.where(creative_id: source_creative_id, topic_id: source_topic_id, user_id: recipient_id, private: false)
          .where("id > ?", source_comment_id).exists?
      end
    end
  end
end
