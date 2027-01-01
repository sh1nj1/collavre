# frozen_string_literal: true

module Collavre
  module AiAgent
    # Prompt preamble for a turn in a sub-topic: the message the sub-topic was
    # started from, and the passage of it the user picked. A sub-topic's own
    # history does not contain that message (it lives in the parent topic), so
    # without this the agent would answer a question about text it never saw.
    class SubTopicContext
      MESSAGE_LIMIT = 12_000

      def self.prepend_to(text, comment, agent = nil)
        topic = comment&.topic
        return text unless topic&.sub_topic?

        anchor = Comment.public_only.unblocked.find_by(
          id: topic.anchor_comment_id, creative_id: topic.creative_id, topic_id: topic.parent_topic_id
        )
        return text unless anchor

        context = new(topic, anchor).text
        marker = SubTopicRevision.marker(comment, anchor, agent)
        context << "\n" << InternalPrompt.fetch(:sub_topic_revise, marker: marker) if marker
        "#{context}\n\n#{text}"
      end

      def initialize(topic, anchor)
        @topic = topic
        @anchor = anchor
      end

      def text
        parts = [ InternalPrompt.fetch(:sub_topic_intro, author: author, parent: @topic.parent_topic.name) ]
        parts << InternalPrompt.fetch(:sub_topic_quote, quote: @topic.anchor_quote) if @topic.anchor_quote.present?
        parts << InternalPrompt.fetch(:sub_topic_message, content: @anchor.content.to_s.truncate(MESSAGE_LIMIT))
        parts.join("\n")
      end

      private

      def author
        @anchor.user&.display_name || I18n.t("collavre.comments.system_user")
      end
    end
  end
end
