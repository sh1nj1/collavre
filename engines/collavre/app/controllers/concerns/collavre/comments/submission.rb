module Collavre
  module Comments
    module Submission
      private

      def submit_comment(images)
        feedback = Comments::MentionFeedback.new(@comment, enabled: params[:check_feedback] == "1" && !inbox_system_comment?)
        if (prompt = feedback.confirmation(params[:confirmed_feedback_ids]))
          return render json: prompt, status: 428
        end

        @comment.images.attach(images) if images.present?
        if feedback.save { save_comment }
          # Dispatch is handled by Comment#after_create_commit callback
          render_comment_response(status: :created)
        else
          render json: { errors: @comment.errors.full_messages }, status: :unprocessable_entity
        end
      rescue Comments::MentionFeedback::Blocked
        render json: { errors: [ t("collavre.creatives.share.can_not_share_by_no_access_in_parent") ] }, status: :forbidden
      rescue InboxReplyService::DeliveryError
        render json: { errors: [ I18n.t("collavre.comments.inbox_reply_failed") ] }, status: :conflict
      end

      def save_comment
        picked = params[:inbox_alarm_picked].present?
        return InboxReplyService.save(@comment, alarm_id: params[:inbox_alarm_id], picked: picked) if inbox_system_comment?

        response = ::Comments::CommandProcessor.new(comment: @comment, user: Current.user).call
        if response.present?
          @comment.content = "#{@comment.content}\n\n#{response}"
          @comment.skip_dispatch = true
        end
        @comment.save
      end

      def inbox_system_comment?
        @creative.inbox? && @comment.topic&.name == Creative::SYSTEM_TOPIC_NAME
      end
    end
  end
end
