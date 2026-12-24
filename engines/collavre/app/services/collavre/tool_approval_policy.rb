# frozen_string_literal: true

module Collavre
  # Whether a tool call must wait for human approval: a dynamic McpTool or a
  # system tool may require it globally, and an agent may require it for its
  # own calls via agent_conf `approval: { tools: [...] }` — so one agent can
  # gate its write tools without changing them for every other agent.
  class ToolApprovalPolicy
    # Check every executable wrapper without changing the call persisted for
    # approval and conversation replay. Discovery never executes its target.
    def self.required_for_call?(tool_call, agent: nil)
      calls(tool_call.name, tool_call.arguments).any? { |name, _| required?(name, agent: agent) }
    end

    # A tool that acts on the creative owner's account (it declares
    # creative_owner_approval?) can only be approved by that owner — never by
    # the calling agent's owner, who decides for a screening-flagged turn.
    def self.creative_owner_only?(tool_name, arguments = nil)
      calls(tool_name, arguments).any? { |name, _| system_tool_declares?(name, :creative_owner_approval?) }
    end

    def self.argument_error(tool_call)
      name, arguments = calls(tool_call.name, tool_call.arguments).last
      return unless name == "creative_create_service"

      Tools::CreativeCreateService.new.approval_error(arguments)
    end

    # The named tool followed by every tool its meta_tool wrappers would run.
    def self.calls(name, arguments)
      chain = []
      loop do
        chain << [ name, arguments ]
        break unless name == "meta_tool" && arguments.is_a?(Hash)

        args = arguments.stringify_keys
        break unless %w[run call].include?(args["action"])

        name, arguments = args["tool_name"], args["arguments"]
      end
      chain
    end
    private_class_method :calls

    def self.required?(tool_name, agent: nil)
      if tool_name == "new_task"
        return true if %w[creative_create_service topic_update topic_message_create].any? { |name| required?(name, agent: agent) }
      end

      McpTool.find_by(name: tool_name)&.requires_approval? ||
        system_tool_requires_approval?(tool_name) ||
        agent_requires_approval?(agent, tool_name)
    end

    def self.agent_requires_approval?(agent, tool_name)
      return false unless agent

      Array(agent.parsed_agent_conf.dig("approval", "tools")).map(&:to_s).include?(tool_name.to_s)
    end

    def self.system_tool_requires_approval?(tool_name)
      system_tool_declares?(tool_name, :requires_approval?)
    end
    private_class_method :system_tool_requires_approval?

    def self.system_tool_declares?(tool_name, predicate)
      klass = ToolMeta.registry.find { |service| service.tool_metadata[:name] == tool_name }
      klass.respond_to?(predicate) && klass.public_send(predicate)
    end
    private_class_method :system_tool_declares?
  end
end
