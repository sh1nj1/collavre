# frozen_string_literal: true

module Collavre
  module Orchestration
    # Keeps only comments that may become a deferred task's next trigger.
    class DeferredTriggerScope
      SELF_AUTHORED_COMMENT_ID_KEY = "self_authored_trigger_comment_id"

      def self.for(task, context)
        new(task, context).relation
      end

      def self.reanchor_payload(task, context, comment)
        payload = TaskCoalescer.reanchor_payload(context, comment)
        deliberate_id = context[SELF_AUTHORED_COMMENT_ID_KEY]
        return payload unless deliberate_id.to_i == comment.id && comment.user_id == task.agent_id

        context.key?("sender") ? payload.merge("sender" => context["sender"]) : payload.except("sender")
      end

      def initialize(task, context)
        @task = task
        @context = context
      end

      def relation
        scope = Comment.public_only.without_approval_action
          .where(creative_id: @context.dig("creative", "id"), topic_id: @context.dig("topic", "id"))
        eligible = scope.where.not(user_id: [ @task.agent_id, nil ])
        eligible = eligible.or(deliberate_self_trigger(scope)) if deliberate_self_trigger_id
        eligible = eligible.or(own_userless_anchor(scope))
        eligible = eligible.where.not(id: review_message_ids)
        eligible = eligible.where.not(id: other_workflow_instruction_ids)
        eligible = eligible.where.not(id: other_keep_comment_id) if other_keep_comment_id

        TaskCoalescer.reanchor_scope_for_workspace_principal(eligible.order(id: :desc), @task)
      end

      private

      # An ordinary waiter cannot acquire the current keep instruction: its
      # dispatch has a separate generation and must retain its own Task.
      def other_keep_comment_id
        return @other_keep_comment_id if defined?(@other_keep_comment_id)

        config = LoopState.fetch(@context.dig("creative", "id"), topic: @context.dig("topic", "id"))
        id = config&.dig("current_comment_id") if config&.dig("source") == "keep"
        @other_keep_comment_id = id unless id == @context.dig("comment", "id")
      end

      # A workflow instruction is posted under a person's name but belongs to the
      # workflow task created for it, whichever agent runs that task.
      def other_workflow_instruction_ids
        CommentAuthorship.where(source: "workflow_start").where.not(comment_id: @context.dig("comment", "id"))
          .select(:comment_id)
      end

      # An integration message has no user. It is never a destination, but the
      # waiter it started must be able to stay on it.
      def own_userless_anchor(scope)
        scope.where(id: @context.dig("comment", "id"), user_id: nil)
      end

      def deliberate_self_trigger(scope)
        scope.where(id: deliberate_self_trigger_id, user_id: @task.agent_id)
      end

      def deliberate_self_trigger_id
        @context[SELF_AUTHORED_COMMENT_ID_KEY]
      end

      def review_message_ids
        Comment.own_turn_messages
          .where(creative_id: @context.dig("creative", "id"), topic_id: @context.dig("topic", "id"))
          .select(:id)
      end
    end
  end
end
