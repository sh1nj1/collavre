# frozen_string_literal: true

module Collavre
  # Registers an AI agent for a human owner. The web form and Kollavy's
  # ai_agent_create tool both go through here, so a name is all either needs:
  # the id, instructions, trigger and LLM fall back to the defaults below.
  class AgentRegistration
    AUTO_TRIGGER = 'event_name == "comment_created"'
    MENTION_TRIGGER = "chat.mentioned_user.id == agent.id"
    EMAIL_DOMAIN = "ai.local"
    FALLBACK_ID = "agent"
    DEFAULT_VENDOR = "google"
    DEFAULT_MODEL = "gemini-3.5-flash-lite"
    CLI_PROXY_VENDOR = "cli_proxy"
    CLI_PROXY_MODEL = "paperclip/claude_local"
    # The vendor select lists Gemini as "google"; the env default may say "gemini".
    VENDOR_ALIASES = { "gemini" => "google" }.freeze

    attr_reader :agent, :shared_creative_id

    # The LLM a new agent starts on: CLI Proxy, on the gateway being set up or
    # else the owner's usable gateway serving the fewest agents. The gateway is
    # nil when the owner has none to offer yet.
    def self.llm_defaults(owner, gateway: nil)
      gateway ||= least_loaded_gateway(owner)
      { llm_vendor: CLI_PROXY_VENDOR, llm_model: gateway_model(gateway), agent_gateway: gateway }
    end

    # What a registration without an explicit LLM falls back to when the owner
    # has no gateway: the system default provider.
    def self.system_llm_defaults
      vendor = ENV.fetch("COLLAVRE_DEFAULT_LLM_VENDOR", DEFAULT_VENDOR).to_s.strip.downcase
      {
        llm_vendor: VENDOR_ALIASES.fetch(vendor, vendor),
        llm_model: ENV.fetch("COLLAVRE_DEFAULT_LLM_MODEL", DEFAULT_MODEL),
        agent_gateway: nil
      }
    end

    # Ties keep the gateway list's name order.
    def self.least_loaded_gateway(owner)
      gateways = owner.owned_agent_gateways.active.order(:name).to_a
      counts = User.where(agent_gateway_id: gateways.map(&:id)).group(:agent_gateway_id).count
      gateways.select { |gateway| usable_gateway?(gateway, counts.fetch(gateway.id, 0)) }
              .min_by { |gateway| counts.fetch(gateway.id, 0) }
    end
    private_class_method :least_loaded_gateway

    # Without an identity secret a gateway serves one agent at most, and only
    # in shared mode (User#validate_cli_proxy_gateway).
    def self.usable_gateway?(gateway, agent_count)
      return false unless gateway.chat_capable?

      gateway.identity_secret.present? || (agent_count.zero? && gateway.shared?)
    end
    private_class_method :usable_gateway?

    # The engine the gateway's newest agent runs on is known to work there.
    def self.gateway_model(gateway)
      return CLI_PROXY_MODEL unless gateway

      gateway.agents.where(llm_vendor: CLI_PROXY_VENDOR).where.not(llm_model: [ nil, "" ])
             .order(id: :desc).pick(:llm_model) || CLI_PROXY_MODEL
    end
    private_class_method :gateway_model

    # "Code Reviewer" -> "code_reviewer"; a name with no ASCII letters or digits
    # (e.g. Korean) falls back to "agent". Taken ids get a short random suffix.
    def self.generate_id(name)
      base = name.to_s.parameterize(separator: "_").presence || FALLBACK_ID
      candidate = base
      candidate = "#{base}_#{SecureRandom.hex(2)}" while User.exists?(email: email_for(candidate))
      candidate
    end

    def self.email_for(ai_id)
      "#{ai_id.to_s.strip.downcase}@#{EMAIL_DOMAIN}"
    end

    # attributes: name plus any of ai_id, system_prompt, routing_expression,
    # llm_vendor, llm_model, llm_api_key, gateway_url, agent_gateway, tools,
    # searchable, agent_conf, reasoning_effort, codex_fast_mode.
    def initialize(owner:, attributes:, creative_id: nil)
      @owner = owner
      @attributes = attributes.to_h.symbolize_keys
      @creative_id = creative_id
    end

    # Returns true when the agent was saved; `agent.errors` explains a failure.
    def call
      @agent = User.new(agent_attributes)
      saved = User.transaction do
        next false unless @agent.save

        LlmModel.remember!(vendor: @agent.llm_vendor, name: @agent.llm_model, creator: @owner)
        Contact.ensure(user: @owner, contact_user: @agent)
        share_to_creative
        create_inbox_topic
        true
      end
      notify_created if saved
      saved
    end

    private

    def agent_attributes
      {
        name: @attributes[:name].to_s.strip,
        email: self.class.email_for(@attributes[:ai_id].presence || self.class.generate_id(@attributes[:name])),
        password: SecureRandom.hex(36),
        system_prompt: @attributes[:system_prompt].presence || AiClient::SYSTEM_INSTRUCTIONS,
        routing_expression: @attributes.fetch(:routing_expression, AUTO_TRIGGER),
        tools: Array(@attributes[:tools]).compact_blank,
        searchable: ActiveModel::Type::Boolean.new.cast(@attributes[:searchable]) || false,
        agent_conf: @attributes[:agent_conf].presence,
        email_verified_at: Time.current,
        created_by_id: @owner.id
      }.merge(llm_attributes)
    end

    # An explicit vendor is taken as given (its model and gateway included);
    # without one the whole LLM setup comes from the defaults.
    def llm_attributes
      chosen = @attributes[:llm_vendor].present? ? @attributes : default_llm
      {
        llm_vendor: chosen[:llm_vendor],
        llm_model: chosen[:llm_model],
        agent_gateway: chosen[:agent_gateway],
        llm_api_key: @attributes[:llm_api_key],
        gateway_url: @attributes[:gateway_url],
        reasoning_effort: @attributes[:reasoning_effort],
        codex_fast_mode: ActiveModel::Type::Boolean.new.cast(@attributes[:codex_fast_mode]) || false
      }
    end

    # CLI Proxy cannot run without a gateway, so an owner who has none still
    # gets a working agent on the system default provider.
    def default_llm
      defaults = self.class.llm_defaults(@owner)
      defaults[:agent_gateway] ? defaults : self.class.system_llm_defaults
    end

    # Access is resolved against a linked creative's origin, so a grant on the
    # shell itself would give the agent nothing.
    def share_to_creative
      return if @creative_id.blank?

      creative = Creative.find_by(id: @creative_id)&.effective_origin
      return unless creative&.has_permission?(@owner, :admin)

      CreativeShare.find_or_create_by!(creative: creative, user: @agent) do |share|
        share.shared_by = @owner
        share.permission = :feedback
      end
      @shared_creative_id = creative.id
    end

    def create_inbox_topic
      return if @agent.claude_channel_agent? || !@agent.supports?(:chat)

      inbox = @owner.inbox_creative
      inbox.with_lock { InboxAgentTopic.create!(inbox, @agent) }
    end

    def notify_created
      owner, agent = @owner, @agent
      ActiveRecord.after_all_transactions_commit do
        ActiveSupport::Notifications.instrument(OnboardingNotices::AI_AGENT_CREATED, user: owner, agent: agent)
      end
    end
  end
end
