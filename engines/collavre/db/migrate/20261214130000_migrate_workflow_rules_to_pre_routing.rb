# frozen_string_literal: true

class MigrateWorkflowRulesToPreRouting < ActiveRecord::Migration[8.1]
  class RuleCreative < ActiveRecord::Base
    self.table_name = "creatives"
  end

  def up
    rename_event("pre_dispatch", "pre_routing")
  end

  def down
    rename_event("pre_routing", "pre_dispatch")
  end

  private

  def rename_event(from, to)
    rules = RuleCreative.where("data->>'kind' = ? AND data->'workflow_rule'->>'on' = ?", "workflow_rule", from)
    rules.find_each do |creative|
      creative.with_lock do
        data = creative.data.deep_dup
        rule = data["workflow_rule"]
        next unless data["kind"] == "workflow_rule" && rule.is_a?(Hash) && rule["on"] == from

        update_event(data, rule, to)
        creative.update_columns(data: data)
      end
    end
  end

  def update_event(data, rule, to)
    authorization = Collavre::Workflow::HookAuthorization
    stamp = data.delete(authorization::KEY)
    valid = stamp.is_a?(Hash) && stamp["digest"] == authorization.digest(rule)
    rule["on"] = to
    # A stale stamp must never become valid just because the event changed.
    data[authorization::KEY] = stamp.merge("digest" => authorization.digest(rule)) if valid
  end
end
