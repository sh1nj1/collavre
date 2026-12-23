# frozen_string_literal: true

module Collavre
  # Direct providers share the inline login card and replay lifecycle, but have
  # no proxy workspace or remote authentication session.
  class ProviderLogin
    VENDORS = %w[openai google gemini anthropic typesafe].freeze
    ENDPOINTS = %w[openai typesafe].freeze

    class Required < StandardError
      attr_reader :engine

      def initialize(engine)
        @engine = engine
        super("Provider connection required")
      end
    end

    # An offline agent may answer a direct human request with a setup card
    # only. Never widen ambient, workflow, quota or channel routing.
    def self.setup_turn?(agent, context)
      return false unless context && context["event_name"] == "comment_created" && context.dig("sender", "is_ai") == false
      return false if context.dig("comment", "id").blank? || automated_loop_turn?(context)
      return false if agent.claude_channel_agent? || Quota::Recovery.window_blocked?(agent)
      return false unless VENDORS.include?(agent.llm_vendor.to_s.strip.downcase)
      return false unless addressed?(agent, context)

      new(agent).needs_setup?
    end

    def self.automated_loop_turn?(context)
      context["comment"].values_at("keep_loop_generation", "loop_instruction", Orchestration::RuleTurnAdmission::KEY).any?
    end

    def self.addressed?(agent, context)
      ids = SystemEvents::ContextBuilder.mentioned_ids_in(context)
      return ids.include?(agent.id) if ids.any?

      Topic.exists?(id: context.dig("topic", "id"), creative_id: context.dig("creative", "id"), primary_agent_id: agent.id)
    end

    def needs_setup?
      return true if %w[authentication_failed invalid_endpoint connection_failed].include?(@agent.endpoint_health_error)
      return @agent.llm_api_key.blank? if @vendor == "typesafe"
      return false if @vendor == "openai" && !OpenaiEndpoint.official?(@agent.gateway_url)

      AgentHealth::EndpointRequest.new(agent: @agent).headers.except("Accept", "anthropic-version").values.none?(&:present?)
    end

    def self.required?(error)
      case error
      when RubyLLM::ConfigurationError, RubyLLM::UnauthorizedError, RubyLLM::ForbiddenError, RubyLLM::ConnectionError
        true
      when RubyLLM::Error
        return true if error.response&.body.to_s.include?("API_KEY_INVALID")

        error.message.match?(/API_KEY_INVALID|API key not valid/i)
      end
    end

    def self.binding_for(agent)
      values = [ agent.id, agent.llm_vendor, agent.llm_model, agent.gateway_url, agent.llm_api_key ]
      if agent.llm_api_key.blank? && AgentHealth::EndpointRequest::VENDORS.include?(agent.llm_vendor.to_s.strip.downcase)
        values << AgentHealth::EndpointRequest.new(agent: agent).headers
      end
      OpenSSL::HMAC.hexdigest("SHA256", Rails.application.secret_key_base, values.to_json)
    end

    def initialize(agent)
      @agent = agent
      @vendor = agent.llm_vendor.strip.downcase
    end

    def session
      fields = { engine: @vendor, flow: "provider", status: "pending", model: @agent.llm_model }
      if ENDPOINTS.include?(@vendor)
        fields[:base_url] = valid_endpoint?(@agent.gateway_url.presence) ? @agent.gateway_url.to_s : ""
      end
      fields
    end

    # Never reuse a stored secret at a submitted endpoint. The normal client
    # resolves shared keys and keyless OpenAI-compatible gateways.
    def verified_attributes(model:, secret:, base_url:)
      model = model.to_s.strip
      return if model == "claude-code" || model.blank? || model.length > LlmModel::MAX_NAME_LENGTH

      attributes = { llm_model: model, llm_api_key: secret.to_s.strip.presence }
      if ENDPOINTS.include?(@vendor)
        attributes[:gateway_url] = base_url.to_s.strip.presence
        return unless valid_endpoint?(attributes[:gateway_url])
      end
      client = AiClient.new(vendor: @vendor, model: model, system_prompt: "", llm_api_key: attributes[:llm_api_key],
        gateway_url: attributes[:gateway_url], log_interactions: false, request_timeout_seconds: -> { 10 })
      attributes if client.provider_connected?(allow_private_endpoint: @agent.private_endpoint_allowed?)
    end

    private

    def valid_endpoint?(url)
      return true unless url

      uri = URI.parse(url)
      uri.is_a?(URI::HTTP) && uri.host.present? && !uri.userinfo && !uri.query && !uri.fragment
    rescue URI::InvalidURIError
      false
    end
  end
end
