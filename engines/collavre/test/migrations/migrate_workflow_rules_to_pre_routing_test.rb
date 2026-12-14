# frozen_string_literal: true

require "test_helper"
require_relative "../support/workflow_creative_helper"
require_relative "../../db/migrate/20261214130000_migrate_workflow_rules_to_pre_routing"

class MigrateWorkflowRulesToPreRoutingTest < ActiveSupport::TestCase
  include WorkflowCreativeHelper

  Authorization = Collavre::Workflow::HookAuthorization

  setup do
    @parent = create_rule_container
    @rule = create_workflow_rule(parent: @parent, event: "pre_dispatch",
      handler: { "type" => "block", "reason" => "Keep pre_dispatch in free text" })
    @migration = MigrateWorkflowRulesToPreRouting.new
  end

  test "only the migrated event is accepted and the original author still vouches for the rule" do
    original = Authorization.stamp(@rule.data, users(:one))
    @rule.update_columns(data: original)
    assert_nil Collavre::Workflow::Rule.from(@rule)
    assert_not Collavre::SystemEvents::Vocabulary.known?("pre_dispatch")

    @migration.up
    @migration.up
    assert_equal "pre_routing", Collavre::Workflow::Rule.from(@rule.reload).event_name
    assert_equal users(:one), Authorization.new(@rule).author
    assert Authorization.new(@rule).permits?(@parent)

    @migration.down
    assert_equal original, @rule.reload.data
  end

  test "a missing stamp or a stale digest matching the new event cannot grant authorization" do
    stale = create_workflow_rule(parent: @parent, event: "pre_routing", handler: { "type" => "block" })
    data = Authorization.stamp(stale.data, users(:one))
    data["workflow_rule"]["on"] = "pre_dispatch"
    stale.update_columns(data: data)
    other = create_workflow_rule(parent: @parent)
    @parent.update_columns(data: { "workflow_rule" => { "on" => "pre_dispatch" } })
    original = other.data.deep_dup

    @migration.up
    [ stale, @rule ].each do |rule|
      assert_equal "pre_routing", rule.reload.data.dig("workflow_rule", "on")
      assert_nil Authorization.new(rule).author
    end
    assert_equal original, other.reload.data
    assert_equal "pre_dispatch", @parent.reload.data.dig("workflow_rule", "on")
  end
end
