# frozen_string_literal: true

module Collavre
  # The signed-in user's own attention list: what is waiting, what was put off
  # and what was handled. Every row is scoped to the recipient.
  class InboxAttentionsController < ApplicationController
    STATES = %w[pending snoozed done].freeze

    before_action :set_attention, only: %i[resolve reopen snooze]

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

    private

    def waiting_count
      InboxAttention.waiting_count_for(Current.user)
    end

    def scope
      InboxAttention.for_recipient(Current.user)
    end

    # Waiting rows default to oldest first. Other states keep their own order.
    def listed(state)
      case state
      when "snoozed" then scope.snoozed.order(:snoozed_until, :id)
      when "done" then scope.done.order(resolved_at: :desc, id: :desc)
      else
        direction = params[:sort] == "newest" ? :desc : :asc
        scope.waiting.order(created_at: direction, id: direction)
      end
    end

    def set_attention
      @attention = scope.find(params[:id])
    end
  end
end
