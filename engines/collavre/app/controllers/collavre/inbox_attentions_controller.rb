# frozen_string_literal: true

module Collavre
  # The signed-in user's own attention list: what is waiting, what was put off
  # and what was handled. Every row is scoped to the recipient.
  class InboxAttentionsController < ApplicationController
    before_action :set_attention, only: %i[resolve reopen snooze]

    def index
      render(**Comments::AttentionPage.new(creative: Creative.inbox_for(Current.user),
        user: Current.user, params: params).render_options)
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

    def set_attention
      @attention = scope.find(params[:id])
    end
  end
end
