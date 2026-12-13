# frozen_string_literal: true

module Collavre
  module Comments
    # The message a sub-topic was started from, shown by reference (the message
    # itself, not a copy), so it reads, updates and can be quoted exactly as it
    # does in its own topic.
    #
    # A chat that shows it in its own pane beside the messages (source_pane)
    # gets it with every list it loads and never with a page of older or newer
    # messages. Any other client gets it leading the page that holds the
    # sub-topic's oldest message, or the initial page of a sub-topic nobody has
    # written in yet.
    class SubTopicReference
      # The passage of the message the sub-topic is about, nil for all of it.
      attr_reader :quote

      def initialize(creative:, topic_id:, params:)
        @creative = creative
        @topic_id = topic_id
        @params = params
      end

      # +comments+ is the page being rendered, +scope+ every message of the
      # list, +visible_scope+ the messages the user may see.
      def for_page(comments, scope, visible_scope)
        return if @topic_id.blank?

        anchor_id, quote = @creative.topics.where.not(parent_topic_id: nil).where(id: @topic_id)
          .pick(:anchor_comment_id, :anchor_quote)
        return unless anchor_id && shown_with?(comments, scope)

        @quote = quote
        visible_scope.find_by(id: anchor_id)
      end

      private

      def shown_with?(comments, scope)
        return !pagination_request? if source_pane?

        @params[:search].blank? && leads?(comments, scope)
      end

      def source_pane?
        @params[:source_pane].present?
      end

      def leads?(comments, scope)
        return !pagination_request? if comments.empty?

        !scope.where("comments.id < ?", comments.first.id).exists?
      end

      def pagination_request?
        @params[:after_id].present? || @params[:before_id].present?
      end
    end
  end
end
