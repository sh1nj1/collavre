# frozen_string_literal: true

module Collavre
  module Comments
    class RequestComment
      def self.create!(task, **attributes)
        execution = task.workflow_execution if task.workflow_execution_id
        key = execution&.context&.fetch("approval_key", nil)
        return Comment.create!(attributes) unless key

        Topic.find(task.topic_id).with_lock do
          unless Workflow::ApprovalRequest.current?(execution) && execution.context["approval_recipient"] == attributes[:approver].id
            raise ArgumentError, I18n.t("collavre.comments.approve_task_superseded")
          end
          new(key, execution.context.fetch("approval_version"), attributes).create!
        end
      end

      def initialize(key, version, attributes)
        @key, @version, @attributes = key, version, attributes
        @old = Comment.lock.find_by(request_key: key)
      end

      def create!
        payload = JSON.parse(@attributes.fetch(:action))
        if @old && !@old.approval_gate_action["invalidated_at"]
          raise ArgumentError, I18n.t("collavre.comments.approve_task_superseded")
        end
        payload["request_id"] ||= SecureRandom.uuid
        @card = Comment.create!(@attributes.merge(action: payload.to_json, skip_create_notifications: reuse_notice?))
        count = @old ? @old.comment_versions.update_all(comment_id: @card.id) : 0
        version = @card.comment_versions.create!(content: @card.content, external_version_id: @version,
          version_number: count + 1, action_snapshot: @card.approval_snapshot)
        @card.update_columns(selected_version_id: version.id, comment_versions_count: count + 1)
        transfer! if @old
        @card.update_column(:request_key, @key)
        @card
      end

      private

      def reuse_notice?
        return false unless @old

        @attention = @old.sourced_inbox_attentions.where(kind: "approval", recipient: @attributes[:approver]).order(:id).last
        return false unless @attention
        notice = @attention.inbox_comment
        @reuse = !CommentReadPointer.where(creative_id: notice.creative_id, user_id: @attention.recipient_id,
          topic_id: [ nil, notice.topic_id ]).where(last_read_comment_id: notice.id..).exists?
      end

      def transfer!
        @old.quoting_comments.update_all(quoted_comment_id: @card.id)
        @old.comment_reactions.update_all(comment_id: @card.id)
        @old.activity_logs.update_all(comment_id: @card.id)
        @old.review_versions.update_all(review_comment_id: @card.id)
        Topic.where(anchor_comment_id: @old.id).update_all(anchor_comment_id: @card.id)
        CommentSnapshot.where(result_comment_id: @old.id).update_all(result_comment_id: @card.id)
        @old.sourced_inbox_attentions.update_all(source_comment_id: @card.id)
        @attention.reload.reopen! if @reuse
        @old.destroy!
      end
    end
  end
end
