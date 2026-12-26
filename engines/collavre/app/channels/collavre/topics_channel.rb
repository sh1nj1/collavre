module Collavre
class TopicsChannel < ApplicationCable::Channel
  def subscribed
    return reject unless params[:creative_id].present? && current_user

    @creative = Creative.find(params[:creative_id]).effective_origin
    return reject unless @creative.has_permission?(current_user, :feedback)

    # A sub-topic can include a quote from the parent chat.
    stream_for @creative, coder: ActiveSupport::JSON do |payload|
      if Creatives::PermissionChecker.current_allowed?(@creative.id, current_user, :feedback)
        transmit payload
      else
        stop_all_streams
      end
    end
    # User-specific stream for preference sync (e.g. last_topic_changed)
    stream_for "user_#{current_user.id}_creative_#{@creative.id}"
  end
end
end
