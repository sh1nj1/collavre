# frozen_string_literal: true

module Collavre
  module AiAgent
    # Administrator-set text placed before and after every agent's system
    # prompt. Read straight from the database, not the settings cache: a
    # session-backed agent is re-sent its system prompt once per change, so a
    # stale cached value would stick to the session.
    class GlobalPrompt
      KEYS = { prefix: "ai_agent_prompt_prefix", suffix: "ai_agent_prompt_suffix" }.freeze

      def self.wrap(parts, context: {})
        slots = SystemSetting.where(key: KEYS.values).pluck(:key, :value).to_h
        [ render(slots[KEYS[:prefix]], context), *parts, render(slots[KEYS[:suffix]], context) ]
      end

      def self.changed_since?(time)
        SystemSetting.where(key: KEYS.values).where("updated_at > ?", time).exists?
      end

      def self.render(template, context)
        return if template.blank?

        AiSystemPromptRenderer.render(template: template, context: context).strip
      end
      private_class_method :render
    end
  end
end
