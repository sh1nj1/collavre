# frozen_string_literal: true

module Collavre
  module Tools
    # The await_response part of topic_message_create: the turn that waits and
    # the rules it has to meet.
    class ResponseAwaitRequest
      # A Claude Channel turn executes as `delegated`.
      EXECUTING_STATUSES = %w[running delegated].freeze

      attr_reader :task

      # @return [ResponseAwaitRequest, nil] nil when no answer is awaited
      def self.build(await_response, task_id, topic:, person_request:)
        return unless await_response

        new(Current.agent_turn&.dig(:task) || named_task(task_id)).tap { |request| request.validate!(topic, person_request) }
      end

      # An external agent has no turn context, so it names its task.
      def self.named_task(task_id)
        task = Task.find_by(id: task_id)
        reject!(:invalid_task) unless task && Current.user && TaskCaller.authorized?(task, Current.user)
        # The answer goes to the task's agent, so its tool selection applies
        # even when the CLI authenticates with its creator's token.
        AgentToolPermission.authorize_call!("topic_message_create", agent: task.agent)
        task
      end

      def self.reject!(key)
        raise ArgumentError, I18n.t("collavre.response_await.errors.#{key}")
      end

      def initialize(task)
        @task = task
      end

      def validate!(topic, person_request)
        self.class.reject!(:person_request) if person_request
        self.class.reject!(:same_topic) if topic.id == task.topic_id
        # The step would settle, and the next one start, before the answer.
        self.class.reject!(:workflow) if task.workflow?
      end

      # In the transaction that saves the instruction, so neither exists alone.
      def register!(comment)
        locked = Task.lock.find(task.id)
        self.class.reject!(:invalid_task) unless locked.status.in?(EXECUTING_STATUSES)
        self.class.reject!(:already_awaiting) if Orchestration::ResponseAwait.for_task(locked)

        locked.task_actions.create!(action_type: Orchestration::ResponseAwait::ACTION_TYPE, status: "pending",
          payload: Orchestration::ExecutionFence.tag(locked, comment_id: comment.id))
      end

      def reject_unanswerable!(agents)
        self.class.reject!(:no_responder) if agents.blank?
      end

      def result
        { await_response: { status: "pending", instruction: I18n.t("collavre.response_await.pending") } }
      end
    end
  end
end
