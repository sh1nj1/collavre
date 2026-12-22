# frozen_string_literal: true

module Collavre
  class InboxAttention < ApplicationRecord
    # An attention follows the state of what it points at: it is done once the
    # approval is decided, once the recipient answers where the request was made,
    # or once the requested access is granted. Reading it changes nothing.
    module AutoResolution
      extend ActiveSupport::Concern

      class_methods do
        def native_gate(source)
          gate = source.approval_gate_action
          gate if gate && gate["mode"] != "async"
        end

        def inactive_gate?(source)
          gate = native_gate(source)
          return false unless gate

          task = Task.pending_approval.find_by(id: gate["task_id"])
          pending = task&.pending_tool_call
          !Task.approval_gate_kind?(pending) || pending["tool_call_id"] != gate["tool_call_id"] || pending["decision"].present?
        end

        def resolve_for_closed_gate(task)
          unresolved.where(kind: "approval", source_creative_id: task.creative_id).includes(:source_comment).find_each do |row|
            source = row.source_comment
            next unless source && native_gate(source)&.fetch("task_id", nil).to_s == task.id.to_s

            row.resolve!(via: source.action_executed_at ? source.attention_decision : "cancelled")
          end
        end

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
            .where(arel_table[:kind].not_eq("handoff").or(arel_table[:inbox_comment_id].lt(reply.id)))
          sourced = candidates.joins(:source_comment)
            .where(Comment.table_name => { creative_id: reply.creative_id, topic_id: reply.topic_id })
            .where(arel_table[:source_comment_id].lt(reply.id))
          unsourced = candidates.where(kind: "handoff", source_comment_id: nil,
            source_creative_id: reply.creative_id, source_topic_id: reply.topic_id)
          [ sourced, unsourced ].each { |scope| scope.find_each { |attention| attention.resolve!(via: "replied") } }
        end

        # A share changed on the creative or above it, for the user who asked or
        # for everyone. Whether that grants what was asked is decided by their
        # effective access now (closest share wins, personal over public), read
        # from the shares themselves because the permission cache lags a commit.
        def resolve_for_share(share)
          return unless share.creative

          requests = unresolved.where(kind: "review", source_comment_id: nil)
            .where.not(requested_permission: nil)
            .where(source_creative_id: share.creative.self_and_descendants.select(:id))
          requests = requests.where(actor_id: share.user_id) if share.user_id
          requests.find_each { |attention| attention.resolve!(via: "granted") if attention.access_granted? }
        end
      end

      def access_granted?
        Creatives::PermissionChecker.current_allowed?(source_creative_id, actor, requested_permission.to_sym)
      end

      # Notifications are delivered by a job, so the decision or the answer can
      # be there before the attention is. Settle it at once in that case rather
      # than wait for an event that already happened.
      def reconcile!
        return if done?
        if requested_permission.present?
          resolve!(via: "granted") if access_granted?
          return
        end
        return unless source_comment

        if kind == "approval"
          reconcile_approval!
        elsif kind.in?(InboxAttention::REPLY_KINDS) && answered?
          resolve!(via: "replied")
        end
      end

      private

      def reconcile_approval!
        if source_comment.action_executed_at.present?
          resolve!(via: source_comment.attention_decision)
        elsif self.class.inactive_gate?(source_comment)
          resolve!(via: "cancelled")
        end
      end

      def answered?
        # The workflow trigger identifies the topic, but the handoff starts at its notice.
        boundary = kind == "handoff" ? inbox_comment_id : source_comment_id
        Comment.where(creative_id: source_comment.creative_id, topic_id: source_comment.topic_id,
          user_id: recipient_id, private: false).where("id > ?", boundary).exists?
      end
    end
  end
end
