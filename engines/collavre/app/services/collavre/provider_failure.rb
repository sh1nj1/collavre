module Collavre
  module ProviderFailure
    KEY = "provider_failure".freeze
    # Opens the line AiClient#chat streams into a reply when the provider fails.
    BANNER = "⚠️ AI Error:".freeze

    # Generic, vendor-neutral infrastructure-error signatures. Vendor engines
    # register their own provider-specific signatures (e.g. an OpenClaw gateway
    # error banner) via register_infrastructure_error_pattern, so core names no
    # vendor here.
    BUILTIN_INFRASTRUCTURE_ERROR_PATTERNS = [
      /(?:request|connection|server)\s+timed?\s*out/i,
      /connection\s*(refused|reset|closed)/i,
      /internal\s*server\s*error/i,
      /\b50[234]\b.*(?:error|gateway|unavailable)/i
    ].freeze

    # Reverse-tunnel gateway failures, worded as GatewayTunnel reports them.
    # Matched only on the "⚠️ AI Error:" line so a reply that merely discusses
    # a gateway failure (e.g. a fix summary) is not retried as one.
    GATEWAY_ERROR_BANNER_PATTERN =
      /Gateway error: |gateway shutting down|Gateway stopped responding|Gateway lost the request/

    class << self
      def registered_infrastructure_error_patterns
        @registered_infrastructure_error_patterns ||= []
      end

      def register_infrastructure_error_pattern(pattern)
        registered_infrastructure_error_patterns << pattern unless registered_infrastructure_error_patterns.include?(pattern)
      end

      def infrastructure_error_patterns
        BUILTIN_INFRASTRUCTURE_ERROR_PATTERNS + registered_infrastructure_error_patterns
      end
    end

    # Provider rejections of an oversized prompt, as AiClient#chat streams
    # them into the reply ("⚠️ AI Error: ..."). Matched only on that error
    # line so an agent merely discussing context limits does not stop a loop.
    PROMPT_TOO_LARGE_PATTERNS = [
      /input_too_large/i,
      /context_length_exceeded/i,
      /maximum context length/i,
      /prompt is too long/i,
      /input token count exceeds/i,
      /exceeds the maximum (?:input )?length/i
    ].freeze

    def self.classify(message, content: message)
      return "prompt_too_large" if PROMPT_TOO_LARGE_PATTERNS.any? { |pattern| message.match?(pattern) }
      return "infrastructure" if message.match?(GATEWAY_ERROR_BANNER_PATTERN) ||
        infrastructure_error_patterns.any? { |pattern| content.match?(pattern) }

      "other"
    end

    # Keep the category only, scoped to the reply and the execution that wrote it.
    def self.record(task, comment, kind, generation)
      return unless kind && comment&.id

      Task.transaction do
        row = Task.lock.find_by(id: task.id)
        next unless row&.running? && Orchestration::ExecutionFence.generation(row) == generation

        data = { "kind" => kind, "comment_id" => comment.id, "generation" => generation }
        row.update_columns(trigger_event_payload: (row.trigger_event_payload || {}).merge(KEY => data))
      end
    end

    def self.for_reply(task, comment)
      data = task.trigger_event_payload&.dig(KEY)
      if data.is_a?(Hash) && data["comment_id"] == comment.id &&
          data["generation"] == Orchestration::ExecutionFence.generation(task)
        return data["kind"]
      end

      # Legacy replies and adapters without structured failures.
      content = comment.content.to_s
      classify(content[/⚠️ AI Error:.*/].to_s, content: content)
    end
  end
end
