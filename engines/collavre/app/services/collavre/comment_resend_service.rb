# frozen_string_literal: true

module Collavre
  class CommentResendService
    class NotAllowed < StandardError; end

    COPY_ATTRIBUTES = %w[content private approver_id review_type quoted_comment_id quoted_creative_id quoted_text quote_anchors agent_run_options].freeze

    # Command results are appended to content; skip_dispatch is not persisted.
    # Reject slash-prefixed messages without executing commands to identify them.
    def self.command_message?(comment)
      comment.content.to_s.strip.start_with?("/")
    end

    def initialize(comment:, user:, expected_source: nil)
      @expected_source = expected_source
      @comment = comment
      @user = user
      @creative = comment.creative
      @topic_id = comment.topic_id
    end

    def call
      applied = Comments::TopicMutation.call(@topic_id, @creative.id) do
        @comment.lock!
        validate!
        # Register before saving the replacement so the old session is aborted before dispatch.
        Comment.connection.add_transaction_record(Cleanup.new(-> { @cancelled_tasks.each { |task, status| release_task(task, status) } }))
        replace!
      end
      raise NotAllowed unless applied

      @replacement
    end

    private

    def validate!
      raise NotAllowed unless @comment.user_id == @user.id && !@user.ai_user?
      raise NotAllowed unless @comment.creative_id == @creative.id && @comment.topic_id == @topic_id
      raise NotAllowed unless @creative.has_permission?(@user, :feedback)
      raise NotAllowed if @creative.reload.archived? || @comment.approval_action?
      raise NotAllowed if @comment.private? || self.class.command_message?(@comment)
      validate_topic!
      validate_source! if @expected_source
    end

    def validate_source!
      raise NotAllowed unless @expected_source[:topic_id].to_s == @topic_id.to_s
      raise NotAllowed unless @expected_source[:content] == @comment.content.to_s.gsub("\r\n", "\n")

      later = @creative.comments.where(topic_id: @topic_id).visible_to(@user).where("comments.id > ?", @comment.id)
      raise NotAllowed if later.where.not(user_id: nil).where.not(user_id: Collavre.user_class.ai_agents.select(:id)).exists?
    end

    def validate_topic!
      topic = @comment.topic&.reload
      raise NotAllowed if topic&.archived? || topic&.read_only_feed?
      raise NotAllowed if @creative.inbox? && topic&.name == Creative::SYSTEM_TOPIC_NAME
      raise NotAllowed if @creative.github_markdown? && topic&.name == Creative::CONTENT_TOPIC_NAME
    end

    def replace!
      discarded = later_replies_and_system_messages
      removed = [ @comment, *discarded ]
      @cancelled_tasks = cancel_reply_tasks(discarded)
      @replacement = @creative.comments.build(@comment.attributes.slice(*COPY_ATTRIBUTES))
      @replacement.assign_attributes(user: @user, topic_id: @topic_id, resend_count: @comment.resend_count + 1,
        authorship: @comment.authorship&.copy)
      @replacement.quoted_comment_id = nil if removed.any? { |c| c.id == @replacement.quoted_comment_id }
      @replacement.images.attach(@comment.images.map(&:blob))
      # Quoting comments otherwise cascade-delete, including other people's messages.
      Comment.where(quoted_comment_id: removed.map(&:id)).update_all(quoted_comment_id: nil)
      removed.each do |comment|
        comment.suppress_waiter_cancellation = true
        comment.destroy!
      end
      cancel_source_tasks_and_permissions
      @replacement.save!
    end

    def later_replies_and_system_messages
      later_comments = @creative.comments.where(topic_id: @topic_id).visible_to(@user).without_approval_action
      later_comments = later_comments.where("comments.id > ?", @comment.id)
      replies = later_comments.where(user_id: Collavre.user_class.ai_agents.select(:id))
      replies.or(later_comments.where(user_id: nil)).order(:id).lock.to_a
    end

    def cancel_source_tasks_and_permissions
      Task.where(status: Task::ACTIVE_STATUSES).find_each do |task|
        status = @comment.cancel_task_for_withdrawn_source(task)
        @cancelled_tasks << [ task, status ] if status
      end
      @cancelled_tasks.each { |task, _status| remove_cancelled_permission(task) }
    end

    def cancel_reply_tasks(replies)
      Task.where(id: replies.filter_map(&:task_id)).order(:id).filter_map do |task|
        status = task.cancel_if_active!
        [ task, status ] if status
      end
    end

    def remove_cancelled_permission(task)
      request_id = task.pending_tool_call&.dig("request_id").presence
      return unless request_id

      Comment.where(creative_id: task.creative_id, topic_id: task.topic_id,
                    user_id: task.agent_id).with_approval_action.action_undecided.lock.each do |prompt|
        # The filter may predate a decision this lock waited for.
        next if prompt.action_decided?
        next unless prompt.claude_channel_permission_request_id == request_id

        # Preserve human replies that quote the discarded permission request.
        Comment.where(quoted_comment_id: prompt.id).update_all(quoted_comment_id: nil)
        prompt.destroy!
      end
    end

    def abort_context(task)
      # The source row is gone; retain the task's original topic for session keys.
      @comment.dup.tap { |comment| comment.assign_attributes(creative_id: task.creative_id, topic_id: task.topic_id) }
    end

    def release_task(task, status)
      # Unstarted or suspended tasks do not own the stable topic session; another turn may now use it.
      unless %w[queued pending suspended].include?(status)
        cleanup_step(task) { AgentSessionAbort.call(agent: task.agent, task: task, creative: task.creative, comment: abort_context(task)) }
      end
      cleanup_step(task) { Comment.remove_waiter_notices!(creative_id: task.creative_id, topic_id: task.topic_id, task_ids: task.id) }
      cleanup_step(task) { Comment.remove_stranded_waiting_notices!(creative_id: task.creative_id, topic_id: task.topic_id) }
      if Task::HELD_SLOT_WITHOUT_WORKER.include?(status)
        cleanup_step(task) { Orchestration::ResourceTracker.for(task.agent).release!(task.id) }
        cleanup_step(task) { Orchestration::AgentOrchestrator.dequeue_next_for_topic(task.topic_id, task.creative_id) }
      end
    end

    def cleanup_step(task)
      yield
    rescue StandardError => e
      # A failed step must not suppress slot release, queue drain, or dispatch.
      Rails.logger.warn("[CommentResendService] Cleanup failed task_id=#{task.id} error=#{e.class}")
    end
  end
end
