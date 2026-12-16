# frozen_string_literal: true

module Collavre
  class InboxAttention < ApplicationRecord
    # The server decides, when a notification is written, whether it needs the
    # recipient's attention. Only explicit requests qualify: an approval, a question card, a
    # message that quotes its subject and mentions the recipient (question or
    # review), a permission request, a workflow handoff. A plain mention, a
    # completion report, an added comment or a share stays an ordinary
    # notification.
    module Classification
      extend ActiveSupport::Concern

      class_methods do
        # Kind of attention a mention of the recipient in +comment+ asks for.
        def mention_kind(comment)
          return "question" if comment.question_card.present?
          return unless comment.quoted_comment_id

          comment.review_type_question? ? "question" : "review"
        end

        def track!(inbox_comment:, recipient:, kind:, source_comment: nil, source_creative: nil, source_topic: nil,
                   actor: nil, requested_permission: nil)
          return unless inbox_comment && recipient && kind

          attention = create_or_find_by!(inbox_comment_id: inbox_comment.id) do |row|
            row.assign_attributes(
              recipient_id: recipient.id,
              kind: kind,
              source_comment: source_comment,
              source_creative: source_creative || source_comment&.creative,
              source_topic: source_topic || default_topic(kind, source_comment, source_creative, recipient),
              actor: actor || source_comment&.user,
              requested_permission: requested_permission
            )
          end
          attention.tap(&:reconcile!)
        rescue StandardError => e
          # The notification itself was delivered; losing the attention flag must
          # not take the notification down with it.
          Rails.logger.error("[InboxAttention] track failed for inbox comment #{inbox_comment&.id}: #{e.class} #{e.message}")
          nil
        end

        def default_topic(kind, comment, creative, recipient)
          return comment.topic if comment

          creative&.main_topic(fallback_user: recipient) if kind == "handoff"
        end

        # Approval requests still waiting for a decision when the feature ships.
        def backfill_pending_approvals
          pending = Comment.where.not(action: [ nil, "" ]).where(action_executed_at: nil).where.not(approver_id: nil)
          pending.find_each do |source|
            inbox = Creative.where(user_id: source.approver_id).inboxes.first
            notice = inbox && Comment.where(creative_id: inbox.id, user_id: nil, quoted_comment_id: source.id).order(:id).last
            next unless notice
            next if inactive_gate?(source)

            track!(inbox_comment: notice, recipient: source.approver, kind: "approval", source_comment: source)
          end
        end
      end
    end
  end
end
