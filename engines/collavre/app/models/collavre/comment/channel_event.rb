# frozen_string_literal: true

module Collavre
  class Comment
    # A comment Channel#inject_into_topic! posted for an event that needs
    # someone to look at it (CI failure, merge, review comment, ...).
    module ChannelEvent
      extend ActiveSupport::Concern

      included do
        # Ambient routing must hand this comment to an agent instead of judging
        # it not worth a reply. Not persisted: it only travels in the dispatch
        # payload of the commit that created the comment.
        attribute :always_route, :boolean, default: false

        # routing_owner_ids is a column, unlike always_route: every later door
        # onto this comment (a reload, a waiter re-anchoring onto it) must keep
        # the restriction the first dispatch had.
        scope :outside_owner_scope, ->(owner_id) {
          where(id: where.not(routing_owner_ids: nil).pluck(:id, :routing_owner_ids)
            .filter_map { |id, owners| id unless owners.include?(owner_id) })
        }
      end

      def dispatch_routing
        { always_route: always_route.presence, routing_owner_ids: routing_owner_ids }
      end
    end
  end
end
