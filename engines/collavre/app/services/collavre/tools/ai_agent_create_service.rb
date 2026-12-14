# frozen_string_literal: true

module Collavre
require "sorbet-runtime"
require "rails_mcp_engine"
module Tools
  # Lets Kollavy register an AI agent for the person it is talking to.
  #
  # The agent is never Kollavy's: it belongs to the owner of the conversation's
  # creative — the same person who approves the call — exactly as if they had
  # submitted the "Add AI agent" form themselves. The owner comes from the
  # server-owned turn, never from a tool argument, and the call always waits
  # for approval, so a prompt-injected Kollavy cannot plant agents on its own.
  class AiAgentCreateService
    extend T::Sig
    extend ToolMeta

    TRIGGERS = {
      "auto" => AgentRegistration::AUTO_TRIGGER,
      "mention" => AgentRegistration::MENTION_TRIGGER
    }.freeze

    tool_name "ai_agent_create"
    tool_description <<~DESC.strip
      Register a new AI agent for the user you are talking to. Only a name is
      required; the agent id and the LLM are chosen automatically (the user's
      own gateway when they have one, otherwise the system default model).

      The agent belongs to the owner of the current conversation's creative, is
      added to their contacts and is shared on that creative so it can be
      mentioned there right away. It starts with no tools. The result includes
      edit_path, where the user can change the model, tools and other advanced
      settings.

      Always waits for the user's approval.
    DESC

    tool_param :name, description: "Display name of the agent, e.g. \"Code Reviewer\"."
    tool_param :instructions, description: "What the agent should do and how it should behave (its system prompt). Omit for a general-purpose assistant.", required: false
    tool_param :trigger, description: "When the agent answers: \"auto\" (every new message where it participates, default) or \"mention\" (only when @mentioned).", required: false

    def self.user_permitted?(user)
      Collavre::Kollavy::Identity.agent?(user)
    end

    def self.allowed_user_emails
      [ Collavre::Kollavy::EMAIL ]
    end

    def self.requires_approval?
      true
    end

    sig do
      params(name: String, instructions: T.nilable(String), trigger: T.nilable(String))
        .returns(T::Hash[Symbol, T.untyped])
    end
    def call(name:, instructions: nil, trigger: nil)
      return { error: I18n.t("collavre.mcp_tools.unavailable") } unless self.class.user_permitted?(Current.user)

      creative = conversation_creative
      owner = creative&.user
      return { error: I18n.t("collavre.kollavy.agent_owner_required") } if owner.nil? || owner.ai_user?
      return { error: I18n.t("collavre.kollavy.agent_name_required") } if name.to_s.strip.blank?

      routing_expression = TRIGGERS[trigger.presence || "auto"]
      return { error: I18n.t("collavre.kollavy.agent_trigger_invalid") } unless routing_expression

      register(owner, creative, name: name, system_prompt: instructions, routing_expression: routing_expression)
    end

    private

    def conversation_creative
      task = Current.agent_turn&.dig(:task)
      task.creative if task && task.agent_id == Current.user.id
    end

    def register(owner, creative, attributes)
      registration = AgentRegistration.new(owner: owner, attributes: attributes, creative_id: creative.id)
      return { error: registration.agent.errors.full_messages.to_sentence } unless registration.call

      agent = registration.agent
      {
        success: true,
        id: agent.id,
        name: agent.name,
        email: agent.email,
        owner_id: owner.id,
        llm_vendor: agent.llm_vendor,
        llm_model: agent.llm_model,
        shared_creative_id: registration.shared_creative_id,
        edit_path: Collavre::Engine.routes.url_helpers.edit_ai_user_path(agent)
      }
    end
  end
end
end
