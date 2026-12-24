# frozen_string_literal: true

module Collavre
  module Orchestration
    # The awaited answer a resumed parent turn is given.
    #
    # Stored whole in the continuation's payload, so a retry or a resumed
    # attempt reads the same data, and rendered in front of the trigger by both
    # delivery paths (MessageBuilder and ClaudeChannelAdapter), like ResumeContext.
    module ResponseContext
      KEY = "response_callback"
      CONTENT_LIMIT = 20_000
      INSTRUCTION_LIMIT = 1_000
      SCOPE = "collavre.response_await"

      module_function

      # The child's own words, cut without a summary.
      def content_fields(text)
        return { "content" => text } if text.nil? || text.length <= CONTENT_LIMIT

        { "content" => text[0, CONTENT_LIMIT], "truncated" => true }
      end

      def prepend_to(text, context)
        data = context.is_a?(Hash) ? context[KEY] : nil
        return text unless data.is_a?(Hash)

        "#{render(data)}\n\n#{text}"
      end

      def render(data)
        sections = [
          I18n.t("#{SCOPE}.context", agent: data["agent"], task_id: data["task_id"], topic_id: data["topic_id"], status: data["status"]),
          quoted(I18n.t("#{SCOPE}.instruction_label"), data["instruction"])
        ]
        sections << (data["content"] ? quoted(I18n.t("#{SCOPE}.answer"), data["content"]) : I18n.t("#{SCOPE}.no_answer"))
        sections << I18n.t("#{SCOPE}.truncated", topic_id: data["topic_id"]) if data["truncated"]
        sections.join("\n\n")
      end

      def quoted(label, text)
        "#{label}\n---\n#{text}\n---"
      end
    end
  end
end
