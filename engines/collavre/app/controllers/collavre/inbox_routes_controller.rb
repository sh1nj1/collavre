# frozen_string_literal: true

module Collavre
  class InboxRoutesController < ApplicationController
    def create
      if params[:source_id].present?
        render json: conversation.preview
      else
        candidates = InboxChat::Candidates.new(Current.user, params[:search_tokens]).call
        render json: InboxChat::Advisor.new(Current.user).call(params[:message_text].to_s, candidates)
      end
    end

    def update
      topic = conversation.finish(params)
      render json: { creative_id: topic.creative_id, topic_id: topic.id }
    rescue InboxChat::Conversation::Conflict, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
      head :conflict
    rescue Topics::MoveBlocker::MoveBlockedError, CommentMoveService::MoveError => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    private

    def conversation
      InboxChat::Conversation.new(Current.user, params[:id] || params[:source_id])
    end
  end
end
