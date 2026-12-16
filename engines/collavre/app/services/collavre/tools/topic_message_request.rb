# frozen_string_literal: true

module Collavre
  module Tools
    # The optional "ask a person" part of topic_message_create: a message that
    # quotes its subject and names a review type. It lands in the mentioned
    # person's Needs attention list (InboxAttention) instead of being a plain
    # notification.
    class TopicMessageRequest
      REVIEW_TYPES = %w[question review].freeze

      def initialize(topic, quoted_comment_id, review_type)
        @topic = topic
        @quoted_comment_id = quoted_comment_id
        @review_type = review_type.presence
        validate!
      end

      def present?
        @quoted_comment_id.present?
      end

      def apply(comment)
        return unless present?

        comment.quoted_comment = quoted_comment
        comment.review_type = @review_type
      end

      private

      def validate!
        return if @quoted_comment_id.nil? && @review_type.nil?

        raise ArgumentError, error(:review_type) unless REVIEW_TYPES.include?(@review_type)
        raise ArgumentError, error(:quoted_comment) unless quoted_comment
      end

      # Only a public message of the same creative can be put in front of others.
      def quoted_comment
        return @quoted_comment if defined?(@quoted_comment)

        @quoted_comment = Comment.find_by(id: @quoted_comment_id, creative_id: @topic.creative_id, private: false)
      end

      def error(key)
        I18n.t("collavre.tools.topic_message_create.errors.#{key}")
      end
    end
  end
end
