# frozen_string_literal: true

require "sorbet-runtime"
require "rails_mcp_engine"

module Collavre
  module Tools
    class NewTaskService
      extend T::Sig
      extend ToolMeta

      tool_name "new_task"
      tool_description <<~DESC.strip
        Create one child Creative and post the first instruction in its new Main topic.
        Requires write permission. Defaults to the calling AI agent. Human callers must specify an agent.
        Returns creative_id, topic_id and comment_id. A pending_review draft starts no work.
      DESC
      tool_param :parent_id, description: "Parent Creative ID."
      tool_param :title, description: "Single-line task title."
      tool_param :instruction, description: "Public Markdown instruction for the agent."
      tool_param :primary_agent, required: false, description: "Agent ID, email or exact name."

      sig do
        params(parent_id: Integer, title: String, instruction: String,
          primary_agent: T.nilable(String)).returns(T::Hash[Symbol, T.untyped])
      end
      def call(parent_id:, title:, instruction:, primary_agent: nil)
        validate!(title, instruction)
        Creative.transaction(requires_new: true) do
          result = CreativeCreateService.new.call(parent_id: parent_id, description: title.strip)
          next result unless result[:success] && !result[:pending_review]

          topic = Topic.find_by!(creative_id: result.fetch(:id), name: Creative::MAIN_TOPIC_NAME)
          pin_agent!(topic, primary_agent)
          message = TopicMessageCreateService.new.call(topic_id: topic.id, content: instruction)
          message.slice(:creative_id, :topic_id, :comment_id).merge(success: true)
        end
      end

      private

      def validate!(title, instruction)
        if title.blank? || title.match?(/[\r\n]/)
          raise ArgumentError, I18n.t("collavre.tools.invalid_argument", name: "title")
        end
        raise ArgumentError, I18n.t("collavre.tools.invalid_argument", name: "instruction") if instruction.blank?
      end

      def pin_agent!(topic, primary_agent)
        primary_agent ||= Current.user.id.to_s if Current.user.ai_user?
        if primary_agent.blank? || Topics::AgentResolver::CLEAR_TOKENS.include?(primary_agent.strip.downcase)
          raise ArgumentError, I18n.t("collavre.tools.invalid_argument", name: "primary_agent")
        end

        TopicUpdateService.new.call(topic_id: topic.id, primary_agent: primary_agent)
      end
    end
  end
end
