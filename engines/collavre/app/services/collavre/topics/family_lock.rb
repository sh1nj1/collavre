# frozen_string_literal: true

module Collavre
  module Topics
    # Locks a topic and its sub-topics in id order, the order CommentMoveService
    # uses. A parent can have a higher id than its sub-topic, so an operation
    # that touches both must take this before it locks either one.
    module FamilyLock
      module_function

      def call(topic)
        topics = Topic.unscoped
        topics.where(id: topic.id).or(topics.where(parent_topic_id: topic.id)).order(:id).lock.pluck(:id)
      end
    end
  end
end
