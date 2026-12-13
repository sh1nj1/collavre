# frozen_string_literal: true

module Collavre
  module Topics
    # Starts (or reopens) the sub-topic that discusses one message: a topic
    # folded under the message's own topic, anchored to the message and, when
    # the user selected a passage, to that passage.
    #
    # The discussion is an ordinary topic, so its messages, unread counts,
    # notifications and agent routing stay out of the parent's chat without any
    # of them knowing about sub-topics.
    class SubTopicStarter
      class Error < StandardError; end

      NAME_LENGTH = 32
      QUOTE_LIMIT = 2000
      MARKDOWN_NOISE = /[#*`>_~|\[\]]+/

      def initialize(creative:, user:, comment:, quote: nil)
        @creative = creative
        @user = user
        @comment = comment
        @quote = quote.to_s.strip.first(QUOTE_LIMIT).presence
      end

      # Returns [ topic, created ].
      def call
        topic, created = Topic.transaction do
          parent = lock_parent!
          existing = parent.sub_topics.find_by(anchor_comment_id: comment.id, anchor_quote: quote)
          next [ existing, false ] if existing

          [ create_topic(parent), true ]
        end
        announce(topic) if created
        [ topic, created ]
      end

      private

      attr_reader :creative, :user, :comment, :quote

      def lock_parent!
        parent = comment.topic
        parent&.lock!
        raise Error, I18n.t("collavre.topics.sub_topic.not_startable") unless startable_parent?(parent)

        # The parent lock serializes message moves. Re-read membership and use
        # only a public message to name and anchor a shared topic.
        @comment = Comment.public_only.lock.find_by(id: comment.id, creative_id: creative.id, topic_id: parent.id)
        raise Error, I18n.t("collavre.topics.sub_topic.not_startable") unless comment

        parent
      rescue ActiveRecord::RecordNotFound
        raise Error, I18n.t("collavre.topics.sub_topic.not_startable")
      end

      def startable_parent?(parent)
        parent&.creative_id == creative.id && !parent.history? && !parent.sub_topic?
      end

      def create_topic(parent)
        creative.topics.create!(
          name: unique_name, user: user,
          parent_topic: parent, anchor_comment: comment, anchor_quote: quote
        )
      end

      def unique_name
        base = label
        taken = creative.topics.where("name LIKE ?", "#{Topic.sanitize_sql_like(base)}%").pluck(:name)
        return base unless taken.include?(base) || ReservedName.reserved?(creative, base)

        counter = 2
        counter += 1 while taken.include?("#{base} #{counter}")
        "#{base} #{counter}"
      end

      def label
        text = (quote || comment.content).to_s.gsub(MARKDOWN_NOISE, " ").squish
        text.truncate(NAME_LENGTH, omission: "…").presence || I18n.t("collavre.topics.sub_topic.default_name")
      end

      # Everyone gets the chip and the badge on the anchored message. The
      # payload carries no user_id on purpose: that would make every chat the
      # creator has open select the topic and save it as their last topic,
      # and such a save landing late (a background tab) pulls the creator
      # back here after they have moved on. The chat that started the
      # sub-topic opens it from the response instead.
      def announce(topic)
        payload = { action: "created", topic: Serializer.call(topic) }
        ActiveRecord.after_all_transactions_commit do
          TopicsChannel.broadcast_to(creative, payload)
          comment.broadcast_sub_topics_changed
        end
      end
    end
  end
end
