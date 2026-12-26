# frozen_string_literal: true

module Collavre
  # A dedicated stream keeps previously issued Turbo stream tokens from
  # granting access. Recheck live shares when a connected viewer is downgraded.
  class CommentsChannel < ApplicationCable::Channel
    def subscribed
      creative = Creative.find_by(id: params[:creative_id])
      return reject unless current_user && creative && allowed?(creative.id)

      stream_for creative, coder: ActiveSupport::JSON do |message|
        deliver(creative.id, message)
      end
    end

    private

    def deliver(id, message)
      return stop_all_streams unless allowed?(id)

      transmit message
    end

    def allowed?(id)
      Creatives::PermissionFilter.new(user: current_user).all_readable?([ id ], min_permission: :feedback)
    end
  end
end
