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
        def resolve_for_reply(reply)
          return unless reply.user_id && reply.creative_id

          unresolved
            .where(recipient_id: reply.user_id, kind: REPLY_KINDS)
            .where(source_creative_id: reply.creative_id, source_topic_id: reply.topic_id)
            .where("source_comment_id < ? OR (source_comment_id IS NULL AND kind = 'handoff')", reply.id)
            .find_each { |attention| attention.resolve!(via: "replied") }
        end

        # The owner granted access to the user who asked for it.
        def resolve_for_share(share)
          return unless share.user_id && share.creative_id

          unresolved
            .where(kind: "review", source_comment_id: nil, actor_id: share.user_id, source_creative_id: share.creative_id)
            .find_each { |attention| attention.resolve!(via: "granted") }
        end
      end
    end
  end
end
