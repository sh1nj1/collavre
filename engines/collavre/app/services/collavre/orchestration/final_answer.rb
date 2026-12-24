# frozen_string_literal: true

module Collavre
  module Orchestration
    # The comment a finished turn answered with.
    #
    # Read off the task_actions of the current execution, not off the comments
    # linked to the task: a resumed turn keeps its row, so text an interrupted
    # attempt wrote is still attached to it. A login prompt, a provider error, a
    # partial reply and an empty turn are endings without an answer.
    module FinalAnswer
      REPLY_TYPES = %w[reply_created completion].freeze
      REVISION_TYPE = "review_updated"

      module_function

      def comment_for(task)
        return unless task.done? && answered?(task)

        actions = current_actions(task)
        # An actual reply outranks the record of a message it revised.
        id = actions.reverse_each.find { |action| REPLY_TYPES.include?(action.action_type) }&.payload&.fetch("comment_id", nil) ||
          actions.last&.payload&.fetch("quoted_comment_id", nil)
        comment = Comment.find_by(id: id, private: false) if id
        comment if comment&.content.present?
      end

      def answered?(task)
        payload = task.trigger_event_payload || {}
        failure = payload[ProviderFailure::KEY]
        !payload.key?("engine_login") && !task.ended_undelivered? &&
          !(failure.is_a?(Hash) && failure["generation"] == ExecutionFence.generation(task))
      end

      def current_actions(task)
        generation = ExecutionFence.generation(task)
        task.task_actions.where(status: "done", action_type: [ *REPLY_TYPES, REVISION_TYPE ]).order(:id).select do |action|
          data = action.payload || {}
          data[ExecutionFence::GENERATION_KEY] == generation && data["partial"] != true &&
            (data["comment_id"] || data["quoted_comment_id"])
        end
      end
    end
  end
end
