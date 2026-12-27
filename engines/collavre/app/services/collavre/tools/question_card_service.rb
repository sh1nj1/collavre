# frozen_string_literal: true

module Collavre
  module Tools
    class QuestionCardService
      extend T::Sig
      extend ToolMeta

      tool_name "question_card"
      tool_description <<~DESC.strip
        Ask the people in the current topic several questions at once. Use it when you need decisions or
        missing details before continuing, for example while planning.

        The questions are posted as one message with a slide form: one question per card, with your
        recommended answer and the alternatives. People may answer all, some or none of them, and their
        answers come back as an ordinary text message that quotes each question, possibly reworded or
        extended by hand. The person you work for also finds the card in their Needs attention list. The call does not wait: end your turn after posting and continue when the reply arrives.

        Each question is an object:
        - question (required): the question text.
        - header: a short label for the card, such as "Database".
        - type: single_choice | multiple_choice | text | number | confirm.
          Defaults to single_choice when options are given, otherwise text.
        - options (choice types, #{QuestionCard::OPTION_RANGE.min}-#{QuestionCard::OPTION_RANGE.max}): strings, or objects { label, description, recommended }.
          Mark the option you recommend with recommended: true (at most one for single_choice).
        - allow_other (choice types, default true): also offer a free-text answer.
        - default: your recommended answer for text (string), number (number) and confirm (true or false).
        - placeholder (text, number), min / max (number).

        Outside a native agent turn, pass task_id from the prompt.
      DESC
      tool_param :questions, description: "Array of 1-#{QuestionCard::MAX_QUESTIONS} question objects, in the order they are asked."
      tool_param :title, description: "Short title for the whole card.", required: false
      tool_param :task_id, description: "Current task ID supplied by Collavre in the prompt.", required: false

      def self.requires_approval?
        false
      end

      sig { params(questions: T::Array[T::Hash[String, T.untyped]], title: T.nilable(String), task_id: T.nilable(Integer)).returns(T::Hash[Symbol, T.untyped]) }
      def call(questions:, title: nil, task_id: nil)
        task = Current.agent_turn&.dig(:task) || callable_task(task_id)
        authorize!(task)
        card = QuestionCard.normalize(questions: questions, title: title)
        comment = Comment.create!(creative: task.creative, topic_id: task.topic_id, user: task.agent,
                                  content: QuestionCard.markdown(card), question_card: card,
                                  question_recipient_id: AiAgent::TaskRequester.resolve(task)&.id)
        { status: "posted", comment_id: comment.id, question_count: card["questions"].size,
          instruction: I18n.t("collavre.question_card.posted") }
      rescue ArgumentError, PermissionDeniedError => e
        { error: e.message }
      end

      private

      # An external (CLI) agent has no turn context, so it names its task; the
      # caller must be that task's agent or act for it.
      def callable_task(task_id)
        task = Task.find_by(id: task_id)
        return task if task && Current.user && TaskCaller.authorized?(task, Current.user)

        raise ArgumentError, I18n.t("collavre.question_card.errors.invalid_task")
      end

      def authorize!(task)
        unless task.running? && Topic.exists?(id: task.topic_id, creative_id: task.creative_id)
          raise ArgumentError, I18n.t("collavre.question_card.errors.invalid_task")
        end

        # The card is posted on the agent's behalf, so its tool selection applies
        # even when the CLI authenticates with its creator's token.
        AgentToolPermission.authorize_call!("question_card", agent: task.agent)
        TopicAuthorizer.authorize_creative!(task.creative, :feedback, user: task.agent)
      end
    end
  end
end
