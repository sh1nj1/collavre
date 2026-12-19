# frozen_string_literal: true

module Collavre
  class TasksController < ApplicationController
    def active_statuses
      task_ids = params[:task_ids].to_s.split(",").map(&:to_i).reject(&:zero?)
      return render json: { tasks: [] } if task_ids.empty?

      tasks = Task.where(id: task_ids).includes(:creative)
      results = tasks.filter_map do |task|
        creative = task.creative || Creative.find_by(id: task.trigger_event_payload&.dig("creative", "id"))
        next unless creative&.has_permission?(Current.user, :read)

        { id: task.id, active: task.active? }
      end

      render json: { tasks: results }
    end

    def recheck_quota
      task = Task.find(params[:id])
      creative = task.creative || Creative.find_by(id: task.trigger_event_payload&.dig("creative", "id"))
      return head :forbidden unless creative&.has_permission?(Current.user, :feedback)

      head Quota::Recheck.call(task)
    end

    def reroute_quota
      task = Task.find(params[:id])
      return head :forbidden unless task.creative&.has_permission?(Current.user, :feedback)

      head Quota::Reroute.new(task).call
    end

    def cancel
      task = Task.find(params[:id])
      creative = task.creative || Creative.find_by(id: task.trigger_event_payload&.dig("creative", "id"))

      unless creative && creative.has_permission?(Current.user, :feedback)
        return head :forbidden
      end

      return head :unprocessable_entity unless Orchestration::TaskCancellation.cancel(task)

      abort_agent_session(task)

      head :ok
    end

    private

    def abort_agent_session(task)
      Collavre::AgentSessionAbort.call(agent: task.agent, task: task)
    end
  end
end
