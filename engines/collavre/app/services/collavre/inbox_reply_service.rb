# frozen_string_literal: true

module Collavre
  # Handles inline replies from the inbox System topic.
  # When a user sends a message in their inbox's #System topic,
  # this service finds the most recent notification (alarm) and
  # cross-posts the reply to the original creative/topic that
  # the notification was about.
  class InboxReplyService
    class DeliveryError < StandardError; end

    def self.save(comment, alarm_id:, picked: false)
      Comment.transaction(requires_new: true) do
        next false unless comment.save

        new(comment).call(alarm_id: alarm_id, picked: picked)
        true
      end
    end

    def self.call(comment)
      new(comment).call
    rescue DeliveryError
      nil
    end

    def initialize(comment)
      @comment = comment
      @creative = comment.creative
    end

    def call(alarm_id: nil, picked: false)
      return unless eligible?

      target = reply_target(alarm_id)
      destination_id = destination_id_for(target)
      raise DeliveryError if destination_id.nil? && picked?(target, picked)
      return unless destination_id

      original = Comment.visible_to(@comment.user).find_by(id: destination_id)
      posted = cross_post(original) if original && !original.creative.archived?
      raise DeliveryError unless posted

      raise DeliveryError unless @comment.update_column(:inbox_reply_id, posted.id)
      posted
    end

    private

    def eligible?
      @creative.inbox? &&
        @comment.topic&.name == Creative::SYSTEM_TOPIC_NAME &&
        @comment.user_id.present? &&
        !@comment.user&.ai_user?
    end

    # The message this reply answers. The form names the one it displayed
    # (alarm_id): the latest notification, or any message of the topic the user
    # picked with its Reply button. That one stays the target even when newer
    # notifications arrived while the user was typing. A blank alarm_id means
    # the form showed no target; saving then is refused while a notification
    # exists, so a reply never goes to a notification the user was not shown.
    # Callers that name nothing (alarm_id nil) answer the most recent notification.
    def reply_target(alarm_id)
      return latest_alarm if alarm_id.nil?

      alarm = alarm_id.present? ? earlier_messages.find_by(id: alarm_id) : nil
      raise DeliveryError if alarm.nil? && (alarm_id.present? || latest_alarm)

      alarm
    end

    # A message the user picked with its Reply button, rather than the latest
    # notification the composer answers by default. A picked message had a chat
    # to answer when it was picked; one that lost it since (its comment there was
    # deleted) is refused, so the reply is not saved as if it had been delivered.
    # The default target may have no chat: the reply then just stays in the inbox.
    # The form says when the user picked the target (flagged), since the latest
    # notification can be picked too; any other named message was always picked.
    def picked?(target, flagged)
      target.present? && (flagged || target != latest_alarm)
    end

    def latest_alarm
      alarms.order(id: :desc).first
    end

    # Where an answer to this System topic message goes: a notification points at
    # the comment it reported, an earlier reply at the comment it was posted as.
    def destination_id_for(target)
      return unless target

      target.user_id ? target.inbox_reply_id : target.quoted_comment_id
    end

    # System notifications in this topic before the user's comment. They have
    # user_id: nil and often a quoted_comment pointing to the original comment
    # that triggered the notification.
    def alarms
      earlier_messages.where(user_id: nil)
    end

    def earlier_messages
      @creative.comments
        .where(topic: @comment.topic)
        .where("comments.id < ?", @comment.id)
    end

    def cross_post(original)
      unless original.creative.has_permission?(@comment.user, :feedback)
        Rails.logger.warn(
          "[InboxReplyService] User #{@comment.user_id} lacks :feedback permission " \
          "on creative #{original.creative_id}, skipping cross-post"
        )
        return nil
      end

      cross_posted = Comment.create!(
        creative: original.creative,
        topic: original.topic,
        content: @comment.content,
        agent_run_options: @comment.agent_run_options,
        user: @comment.user,
        quoted_comment: original,
        # quoted_comment is set only for linkage to the message being answered.
        # Mark it as a "question" so review_message? stays false — otherwise the
        # agent's response would update the quoted comment in place (the review
        # flow) instead of posting a new reply. See Comment#review_message?.
        review_type: :question,
        private: false
      )

      copy_images(cross_posted) if @comment.images.attached?

      cross_posted
    rescue StandardError => e
      Rails.logger.error(
        "[InboxReplyService] Failed to cross-post comment #{@comment.id}: " \
        "#{e.class} #{e.message}"
      )
      nil
    end

    def copy_images(target)
      @comment.images.each do |image|
        target.images.attach(image.blob)
      end
    end
  end
end
