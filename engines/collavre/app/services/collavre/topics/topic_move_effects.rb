# frozen_string_literal: true

module Collavre
  module Topics
    class TopicMoveEffects
      def initialize(topic, source_creative, target_creative)
        @topic = topic
        @source_creative = source_creative
        @target_creative = target_creative
      end

      # Sub-topics leave before their parent and arrive after it, so no list
      # shows them as ordinary topics in between.
      def call(current_topic, *current_sub_topics)
        reset_comment_counters
        family = [ [ topic.id, current_topic ], *current_sub_topics ]
        family.reverse_each { |topic_id, current| announce_departure(topic_id, current) }
        family.each { |_topic_id, current| announce_arrival(current) }
      end

      private

      attr_reader :topic, :source_creative, :target_creative

      def announce_departure(topic_id, current)
        return if current&.creative_id == source_creative.id

        TopicsChannel.broadcast_to(source_creative, { action: "deleted", topic_id: topic_id })
      end

      # "created" adds a chip to the live strip, where an archived topic does
      # not belong.
      def announce_arrival(current)
        return unless current&.creative_id == target_creative.id

        action = current.archived? ? "archived" : "created"
        TopicsChannel.broadcast_to(target_creative, { action: action, topic: Serializer.call(current) })
      end

      def reset_comment_counters
        [ source_creative, target_creative ].uniq(&:id).sort_by(&:id).each do |creative|
          Creative.reset_counters(creative.id, :comments)
        end
      end
    end
  end
end
