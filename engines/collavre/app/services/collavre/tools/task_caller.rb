# frozen_string_literal: true

module Collavre
  module Tools
    # Whether an MCP caller may act for an agent's task: the agent itself, the
    # agent's creator, or the user an agent workspace token was issued for.
    module TaskCaller
      module_function

      def authorized?(task, caller)
        workspace = Current.mcp_agent_workspace
        return task.agent == caller || task.agent.created_by_id == caller.id unless workspace

        workspace.agent_id == task.agent_id && (workspace.user || workspace.agent) == caller &&
          (workspace.user_id.nil? || workspace_principal(task) == caller)
      end

      def workspace_principal(task)
        principal = AiAgent::TaskWorkspaceUser.resolve(task)
        return principal if task.trigger_event_payload&.key?("workspace_user_id")

        principal || task.agent.creator
      end
    end
  end
end
