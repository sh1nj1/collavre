# frozen_string_literal: true

module Collavre
  module Topics
    class TopicDestroy
      def initialize(topic:, source_creative:)
        @topic = topic
        @mutation = TopicMutation.new(topic: topic, source_creative: source_creative)
      end

      def call
        Topic.transaction do
          # Deleting the messages locks the sub-topics anchored to them.
          FamilyLock.call(@topic)
          @mutation.call { |topic| [ topic.id, topic.name ].tap { topic.destroy! } }
        end
      end
    end
  end
end
