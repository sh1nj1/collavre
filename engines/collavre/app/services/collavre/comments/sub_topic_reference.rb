# frozen_string_literal: true

module Collavre
  module Comments
    # The first message of a sub-topic's chat: the message it was started from,
    # shown by reference (the message itself, not a copy), so it reads, updates
    # and can be quoted exactly as it does in its own topic.
    #
    # It leads the page that holds the sub-topic's oldest message, or the
    # initial page of a sub-topic nobody has written in yet.
    class SubTopicReference
      def initialize(creative:, topic_id:, params:)
        @creative = creative
        @topic_id = topic_id
        @params = params
      end

      # +comments+ is the page being rendered, +scope+ every message of the
      # list, +visible_scope+ the messages the user may see.
      def for_page(comments, scope, visible_scope)
        return if @topic_id.blank? || @params[:search].present?

        anchor_id = @creative.topics.where.not(parent_topic_id: nil).where(id: @topic_id).pick(:anchor_comment_id)
        return unless anchor_id && leads?(comments, scope)

        visible_scope.find_by(id: anchor_id)
      end

      private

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
