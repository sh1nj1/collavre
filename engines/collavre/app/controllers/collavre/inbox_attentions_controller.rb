# frozen_string_literal: true

module Collavre
  # The signed-in user's own attention list: what is waiting, what was put off
  # and what was handled. Every row is scoped to the recipient.
  class InboxAttentionsController < ApplicationController
    STATES = %w[pending snoozed done].freeze

    before_action :set_attention, only: %i[resolve reopen snooze reply]

    def index
      state = params[:state].presence_in(STATES) || "pending"
      attentions = listed(state).of_kind(params[:kind].presence_in(InboxAttention::KINDS))
        .includes(:inbox_comment, :source_comment, :source_creative, actor: { avatar_attachment: :blob })

      render partial: "collavre/inbox_attentions/list", locals: {
        attentions: attentions.to_a, state: state, filtered: params[:kind].present?, count: waiting_count
      }
    end

    # The badge number: everything waiting, whatever the list is filtered to.
    def count
      render json: { count: waiting_count }
    end

    def resolve
      @attention.resolve!(via: :manual) unless @attention.done?
      head :no_content
    end

    def reopen
      @attention.reopen!
      head :no_content
    end

    def snooze
      until_time = InboxAttention::SnoozePreset.time_for(params[:preset])
      return head :unprocessable_entity if until_time.nil? || @attention.done?

      @attention.snooze!(until_time)
      head :no_content
    end

    # Answers where the request was made; the answer settles the attention.
    def reply
      # Only a notification that quotes its source has somewhere to answer.
      raise InboxReplyService::DeliveryError unless @attention.inbox_comment.quoted_comment_id

      inbox = @attention.inbox_comment.creative
      comment = inbox.comments.build(topic: @attention.inbox_comment.topic, user: Current.user,
        content: params[:content].to_s.strip)

      if InboxReplyService.save(comment, alarm_id: @attention.inbox_comment_id)
        head :no_content
      else
        render json: { error: comment.errors.full_messages.to_sentence }, status: :unprocessable_entity
      end
    rescue InboxReplyService::DeliveryError
      render json: { error: I18n.t("collavre.comments.inbox_reply_failed") }, status: :conflict
    end

    private

    def waiting_count
      InboxAttention.waiting_count_for(Current.user)
    end

    def scope
      InboxAttention.for_recipient(Current.user)
    end

    # Waiting rows oldest first, so the longest wait is on top; history newest first.
    def listed(state)
      case state
      when "snoozed" then scope.snoozed.order(:snoozed_until, :id)
      when "done" then scope.done.order(resolved_at: :desc, id: :desc)
      else scope.waiting.order(:created_at, :id)
      end
    end

    def set_attention
      @attention = scope.find(params[:id])
    end
  end
end
