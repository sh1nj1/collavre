# frozen_string_literal: true

module Collavre
  class Comment
    # A comment Channel#inject_into_topic! posted for an event that needs
    # someone to look at it (CI failure, merge, ...).
    module ChannelEvent
      extend ActiveSupport::Concern

      included do
        # Only the initial dispatch carries this identity. An explicit nil
        # prevents fallback to the Channel bot when access has been revoked.
        attr_accessor :channel_workspace

        # Ambient routing must hand this comment to an agent instead of judging
        # it not worth a reply. Not persisted: it only travels in the dispatch
        # payload of the commit that created the comment.
        attribute :always_route, :boolean, default: false
      end

      def dispatch_routing
        { always_route: always_route.presence }
      end
    end
  end
end
