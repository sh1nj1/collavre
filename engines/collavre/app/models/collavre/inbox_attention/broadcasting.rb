# frozen_string_literal: true

module Collavre
  class InboxAttention < ApplicationRecord
    # Keeps the recipient's Needs attention badge current. It counts what is
    # waiting, so reading the inbox does not clear it; only settling does.
    module Broadcasting
      extend ActiveSupport::Concern

      BADGE_TARGETS = %w[desktop-inbox-attention-badge mobile-inbox-attention-badge].freeze
      BADGE_PARTIAL = "collavre/inbox_attentions/badge"

      included do
        after_commit :broadcast_badge
      end

      class_methods do
        def badge_snapshot(user)
          now = Time.current
          items = for_recipient(user)
          deadline = items.snoozed(now).minimum(:snoozed_until)
          { count: items.waiting(now).count, wake_in_ms: deadline && ((deadline - now) * 1000).ceil }
        end

        def broadcast_badge_to(user, change = {})
          locals = badge_snapshot(user).merge(change)
          BADGE_TARGETS.each do |target_id|
            Turbo::StreamsChannel.broadcast_replace_to([ "inbox", user ], target: target_id,
              partial: BADGE_PARTIAL, locals: locals.merge(badge_id: target_id))
          end
        end

        # The same replacements as a Turbo Stream string, for a channel to
        # transmit to its own subscriber (see InboxBadgeChannel).
        def badge_turbo_stream(user)
          locals = badge_snapshot(user)
          BADGE_TARGETS.map do |target_id|
            Turbo::StreamsChannel.turbo_stream_action_tag(:replace, target: target_id,
              template: ApplicationController.render(partial: BADGE_PARTIAL, formats: [ :html ],
                locals: locals.merge(badge_id: target_id)))
          end.join.html_safe # rubocop:disable Rails/OutputSafety -- Concatenate generated Turbo Stream tags
        end
      end

      private

      def broadcast_badge
        return unless recipient

        if previously_new_record? || destroyed?
          Comment.broadcast_inbox_badge(Creative.inbox_for(recipient), recipient)
        end
        changed_state = waiting? ? "pending" : state
        changed_state = "removed" if destroyed?
        self.class.broadcast_badge_to(recipient, changed_id: id, changed_state: changed_state)
      rescue StandardError => e
        Rails.logger.error("[InboxAttention] badge broadcast failed for #{id}: #{e.class} #{e.message}")
      end
    end
  end
end
