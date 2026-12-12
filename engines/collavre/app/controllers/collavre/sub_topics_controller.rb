# frozen_string_literal: true

module Collavre
  # A sub-topic is a topic that discusses one message of another topic (see
  # Topics::SubTopicStarter). Starting one is a way of replying to a message,
  # so it takes the permission a reply takes (:feedback), not the :write a
  # free-standing topic needs.
  class SubTopicsController < ApplicationController
    before_action :set_creative

    def create
      return render_forbidden unless @creative.has_permission?(Current.user, :feedback)

      comment = @creative.comments.visible_to(Current.user).find(params[:comment_id])
      topic, created = Topics::SubTopicStarter.new(
        creative: @creative, user: Current.user, comment: comment, quote: params[:quote]
      ).call

      render json: Topics::Serializer.call(topic), status: created ? :created : :ok
    rescue Topics::SubTopicStarter::Error => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    # The pinned original: the message this sub-topic was started from.
    def show
      return render_forbidden unless @creative.has_permission?(Current.user, :read)

      topic = @creative.topics.find(params[:id])
      return head :no_content unless topic.sub_topic?

      anchor = @creative.comments.visible_to(Current.user).find_by(id: topic.anchor_comment_id)
      render partial: "collavre/sub_topics/anchor", locals: { topic: topic, anchor: anchor }
    end

    private

    def set_creative
      @creative = Creative.find(params[:creative_id]).effective_origin
    end

    def render_forbidden
      render json: { error: I18n.t("collavre.topics.no_permission") }, status: :forbidden
    end
  end
end
