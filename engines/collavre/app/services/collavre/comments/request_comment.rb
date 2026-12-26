# frozen_string_literal: true

module Collavre
  module Comments
    class RequestComment
      class Superseded < ArgumentError; end

      # Admission and refresh always lock the topic before either task.
      def self.serialize(task, key, &block)
        return task.with_lock(&block) unless key || Workflow::ApprovalRequest.recipient_id(task)

        topic = Topic.find_by(id: task.topic_id, creative_id: task.creative_id)
        raise ArgumentError, I18n.t("collavre.approval_gate.invalid_task") unless topic

        topic.with_lock { task.with_lock(&block) }
      end

      def self.create!(task, request_key: nil, request_version: nil, **attributes)
        execution = task.workflow_execution if task.workflow_execution_id
        key = execution&.context&.fetch("approval_key", nil)
        unless key
          return Comment.create!(attributes) if request_key.nil? && request_version.nil?

          return direct(task, request_key, request_version, attributes) do |direct_key, version, gate|
            gate&.invalidate_approval!("superseded")
            new(direct_key, version, attributes).create!
          end
        end

        Topic.find(task.topic_id).with_lock do
          unless Workflow::ApprovalRequest.current?(execution) && execution.context["approval_recipient"] == attributes[:approver].id
            raise Superseded, I18n.t("collavre.comments.approve_task_superseded")
          end
          new(key, execution.context.fetch("approval_version"), attributes).create!(workflow_task: task)
        end
      end

      # Without a block, validate at the native tool boundary. Check again
      # under the topic lock when the handler actually creates the card.
      def self.direct(task, identifier, version, attributes)
        key = direct_key(task, identifier, version, attributes[:approver])
        version = version&.strip || Digest::SHA256.hexdigest(attributes[:content])
        gates = task.creative.comments.where(topic_id: task.topic_id, request_key: key)
        gates.first&.pending_gate_task&.lock! if block_given?
        gate = block_given? ? gates.lock.first : gates.first
        existing = existing_request(key, version, gate)
        return existing if existing

        yield(key, version, gate) if block_given?
      end

      def self.direct_key(task, identifier, version, approver)
        author = AiAgent::TaskWorkspaceUser.resolve(task)
        unless author && identifier.is_a?(String) && identifier.strip.size.between?(1, 1024) &&
            (version.nil? || (version.is_a?(String) && version.strip.size.between?(1, 1024)))
          raise ArgumentError, I18n.t("collavre.approval_gate.invalid_key")
        end
        Workflow::ApprovalRequest.key_for(task.topic_id, author.id, task.agent_id, approver.id, identifier.strip)
      end
      private_class_method :direct_key

      def self.existing_request(key, version, gate)
        if gate && gate.selected_version&.external_version_id == version && !gate.approval_gate_action["invalidated_at"]
          return gate.stranded_approval? ? nil : gate
        end

        workflow = Workflow::ApprovalRequest.latest(key)
        if workflow && workflow.context["approval_version"] == version && workflow.rule_snapshot.dig("request", "action") == "request"
          return :duplicate
        end
        if workflow || gate&.comment_versions&.exists?(external_version_id: version)
          raise Superseded, I18n.t("collavre.comments.approve_task_superseded")
        end
      end
      private_class_method :existing_request

      def initialize(key, version, attributes)
        @key, @version, @attributes = key, version, attributes
        @old = Comment.lock.find_by(request_key: key)
      end

      # A resumed task may ask a new question about the same external revision.
      # Replaying the original tool call or delivering the event again must not reopen it.
      def self.follow_up?(gate, task, tool_call_id)
        payload = gate.approval_gate_action
        payload["task_id"] == task.id && payload["tool_call_id"] != tool_call_id &&
          payload.dig("decision", "decision").in?(%w[approved denied])
      end

      def create!(workflow_task: nil)
        payload = JSON.parse(@attributes.fetch(:action))
        if @old && !@old.approval_gate_action["invalidated_at"]
          unless workflow_task && self.class.follow_up?(@old, workflow_task, payload["tool_call_id"])
            raise Superseded, I18n.t("collavre.comments.approve_task_superseded")
          end
          @old.invalidate_approval!("superseded")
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
