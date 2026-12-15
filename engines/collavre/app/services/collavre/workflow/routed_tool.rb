# frozen_string_literal: true

module Collavre
  module Workflow
    class RoutedTool
      Snapshot = Data.define(:creative_id, :tool, :conditions)

      def self.handles?(task)
        task.workflow? && task.workflow_execution.handler == "tool" &&
          !task.task_actions.exists?(action_type: "workflow_decision", status: "done")
      end

      def self.call(task, generation)
        execution = task.workflow_execution
        handler = execution.rule_snapshot.fetch("handler")
        # One invocation per admitted agent. Bind the first distinct match.
        rule = Snapshot.new(execution.rule_id, { "arguments" => {} }.merge(handler), execution.rule_snapshot.fetch("when", {}))
        tool = ToolHook.new(rule, execution.context, agent: task.agent, task: task)
        result = tool.call_once do |name, arguments|
          verify_attempt!(task, generation)
          ToolApproval.request!(task, arguments, generation) if name == "approval_request"
        end
        raise result.reason unless result.decision == "allow"
        task.task_actions.create!(status: "done", action_type: "workflow_tool_completed", payload: { name: handler.fetch("name") })
      end
      def self.verify_attempt!(task, generation)
        task.reload
        raise TaskSuspendedError if Orchestration::ExecutionFence.superseded?(task, generation)
        raise CancelledError unless task.running?
      end
    end
  end
end
