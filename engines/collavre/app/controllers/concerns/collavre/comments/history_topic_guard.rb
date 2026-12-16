# frozen_string_literal: true

module Collavre
  module Comments
    module HistoryTopicGuard
      extend ActiveSupport::Concern

      included do
        before_action :reject_history_topic_comment!, only: :create
      end

      private

      def reject_history_topic_comment!
        topic_id = params.dig(:comment, :topic_id).presence
        topic = @creative.topics.find_by(id: topic_id) if topic_id
        return unless topic&.read_only_feed?

        render json: { error: topic.read_only_message }, status: :forbidden
      end
    end
  end
end
