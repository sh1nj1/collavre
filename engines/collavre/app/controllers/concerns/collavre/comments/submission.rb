module Collavre
  module Comments
    module Submission
      private

      def validate_inbox_route!
        if params[:inbox_route] == "1"
          if InboxChat::Destinations.valid?(Current.user, @creative, params[:inbox_version])
            return true if @comment.topic_id.nil? && params[:inbox_title].is_a?(String) && params[:inbox_title].present?
            return true if InboxChat::Destinations.topics(@creative.topics).exists?(@comment.topic_id)
          end
        elsif !@creative.inbox? || (@comment.topic_id && @comment.topic&.name != Creative::MAIN_TOPIC_NAME)
          return true
        end

        render json: { errors: [ t("collavre.inbox_chat.choose") ] }, status: :conflict
        false
      end

      def save_routed_comment(feedback)
        return feedback.save { save_comment } unless params[:inbox_route] == "1"

        Comment.transaction(requires_new: true) do
          # Topic before creative, the order ordinary comment creation uses.
          if @comment.topic_id
            @comment.topic = InboxChat::Destinations.topics(@creative.topics).lock.find(@comment.topic_id)
          end
          @creative.lock!
          raise ActiveRecord::Rollback unless Creative.uncached { validate_inbox_route! }

          create_inbox_topic if @comment.topic_id.nil?
          raise ActiveRecord::Rollback unless feedback.save { save_comment }

          response.set_header("X-Inbox-Topic", @comment.topic_id.to_s)
          true
        end
      end

      def create_inbox_topic
        name = Topics::UniqueName.for(@creative, params[:inbox_title].squish.first(60))
        topic = @creative.topics.create!(user: Current.user, name: name)
        @comment.topic = topic
        ActiveRecord.after_all_transactions_commit do
          TopicsChannel.broadcast_to(@creative, action: "created", topic: Topics::Serializer.call(topic))
        end
      end

      def submit_comment(images)
        feedback = Comments::MentionFeedback.new(@comment, enabled: params[:check_feedback] == "1" && !inbox_system_comment?)
        if (prompt = feedback.confirmation(params[:confirmed_feedback_ids]))
          return render json: prompt, status: 428
        end

        @comment.images.attach(images) if images.present?
        if save_routed_comment(feedback)
          # Dispatch is handled by Comment#after_create_commit callback
          render_comment_response(status: :created)
        elsif !performed?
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
