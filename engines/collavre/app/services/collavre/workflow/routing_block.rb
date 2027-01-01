# frozen_string_literal: true

module Collavre
  module Workflow
    module RoutingBlock
      # A late decision must not mark an edited message or one moved elsewhere.
      def self.apply(trigger, reason, merged: [])
        Comment.transaction do
          merged.each { |block| mark(trigger, block.comment.id, block.comment.content, reason) }
          mark(trigger, trigger.dig("comment", "id"), trigger.dig("comment", "content"), reason)
        end
      rescue StandardError => e
        Rails.logger.error("[Workflow::RoutingBlock] error=#{e.class.name}")
        false
      end

      def self.mark(trigger, id, content, reason)
        comment = Comment.public_only.lock.find_by(id: id, creative_id: trigger.dig("creative", "id"),
          topic_id: trigger.dig("topic", "id"))
        comment.update!(routing_block_reason: reason.to_s) if comment && comment.content == content
      end
      private_class_method :mark
    end
  end
end
