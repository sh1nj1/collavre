# frozen_string_literal: true

module Collavre
  module Workflow
    class RoutedTool
      Snapshot = Data.define(:creative_id, :tool, :conditions)

      def self.handles?(task)
        task.workflow? && task.workflow_execution.handler == "tool"
      end

      def self.call(task)
        execution = task.workflow_execution
        handler = execution.rule_snapshot.fetch("handler")
        # One invocation per admitted agent. Pattern matching already took place during routing.
        rule = Snapshot.new(execution.rule_id, { "arguments" => {} }.merge(handler), {})
        result = ToolHook.new(rule, execution.context, agent: task.agent, task: task).call.fetch(0)
        raise result.reason unless result.decision == "allow"
        task.task_actions.create!(status: "done", action_type: "workflow_tool_completed", payload: { name: handler.fetch("name") })
      end
    end
  end
end
