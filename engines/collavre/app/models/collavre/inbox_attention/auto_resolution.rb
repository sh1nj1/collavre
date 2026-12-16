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

        # The recipient wrote where the request is: questions, reviews and
        # handoffs raised there before this reply are answered. The place is
        # read from the source message, which may have moved since; only a
        # handoff without one (a stuck task) falls back to its stored topic.
        # A private note is not an answer: the asker never sees it.
        def resolve_for_reply(reply)
          return unless reply.user_id && reply.creative_id && !reply.private?

          candidates = unresolved.where(recipient_id: reply.user_id, kind: REPLY_KINDS)
          sourced = candidates.joins(:source_comment)
            .where(Comment.table_name => { creative_id: reply.creative_id, topic_id: reply.topic_id })
            .where(arel_table[:source_comment_id].lt(reply.id))
          unsourced = candidates.where(kind: "handoff", source_comment_id: nil,
            source_creative_id: reply.creative_id, source_topic_id: reply.topic_id)
          [ sourced, unsourced ].each { |scope| scope.find_each { |attention| attention.resolve!(via: "replied") } }
        end

        # A grant reached the user who asked: their own share, or a public one
        # on the creative or above it.
        def resolve_for_share(share)
          return unless share.creative

          requests = unresolved.where(kind: "review", source_comment_id: nil)
            .where.not(requested_permission: nil)
            .where(source_creative_id: share.creative.self_and_descendants.select(:id))
          requests = requests.where(actor_id: share.user_id) if share.user_id
          requests.find_each { |attention| attention.resolve!(via: "granted") if attention.satisfied_by?(share) }
        end
      end

      def satisfied_by?(share)
        ranks = CreativeShare.permissions
        return false if ranks.fetch(share.permission) < ranks.fetch(requested_permission)

        share.user_id.present? || !personally_shared?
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
        Comment.where(creative_id: source_comment.creative_id, topic_id: source_comment.topic_id,
          user_id: recipient_id, private: false).where("id > ?", source_comment_id).exists?
      end

      # A personal share outranks a public one, so a public grant settles
      # nothing for a requester who has their own entry (a denial included).
      def personally_shared?
        CreativeShare.where(user_id: actor_id, creative_id: source_creative.self_and_ancestors.select(:id)).exists?
      end
    end
  end
end
