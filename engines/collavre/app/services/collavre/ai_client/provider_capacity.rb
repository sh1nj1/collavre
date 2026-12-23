# frozen_string_literal: true

module Collavre
  class AiClient
    # Tells a provider's temporary capacity limit apart from an internal
    # failure and from an exhausted quota. Session quota is classified first
    # (Quota::ExceededError); what reaches here is never a session cap.
    module ProviderCapacity
      # Overload wording from model providers and the CLI proxy, e.g. Codex's
      # "Selected model is at capacity" and Anthropic's "Overloaded".
      CAPACITY = /
        \bat\s+capacity\b|\boverloaded\b|experiencing\s+high\s+demand|
        \bserver_is_overloaded\b|\bovercapacity\b
      /ix
      # A billing cap or exhausted account quota does not clear by waiting
      # a minute, so it keeps the normal failure path.
      NOT_TRANSIENT = /insufficient_quota|billing|credit balance|payment|quota exceeded|exceeded your current quota/i
      # The CLI proxy maps a transient upstream failure (rate limit or model
      # overload) to this code; the proxy's own faults answer 5xx.
      CLI_PROXY_TRANSIENT_CODE = "rate_limit_exceeded"
      # 429 and 529 are the provider pushing back; a 5xx may be our gateway.
      TRANSIENT_ERRORS = [ "RubyLLM::RateLimitError", "RubyLLM::OverloadedError" ].freeze

      module_function

      def transient?(error, vendor:)
        detail = Quota::ExceededError.error_detail(error.try(:response).try(:body))
        texts = [ detail&.dig("code"), detail&.dig("type"), detail&.dig("message"),
                  error.try(:provider_message), error.message ].compact.map(&:to_s)
        return false if texts.any? { |text| NOT_TRANSIENT.match?(text) }

        transient_class?(error) ||
          (vendor == "cli_proxy" && detail&.dig("code") == CLI_PROXY_TRANSIENT_CODE) ||
          texts.any? { |text| CAPACITY.match?(text) }
      rescue StandardError => e
        Rails.logger.debug "AiClient::ProviderCapacity.transient? failed: #{e.class}"
        false
      end

      def transient_class?(error)
        seen = 0
        while error && seen < 10
          return true if TRANSIENT_ERRORS.include?(error.class.name)

          error = error.cause
          seen += 1
        end
        false
      end
    end
  end
end
