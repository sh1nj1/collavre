# frozen_string_literal: true

require "test_helper"
require_relative "../../support/workflow_creative_helper"

module Collavre
  class UserAddedJobTest < ActiveSupport::TestCase
    include WorkflowCreativeHelper

    setup do
      @adapter = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      @owner, @agent = users(:one), users(:ai_bot)
      @agent.update!(endpoint_health_status: :online, endpoint_health_checked_at: Time.current)
      @rules = create_rule_container
      @rule = create_workflow_rule(parent: @rules, event: "user_added",
        handler: { "type" => "agent", "agent_ids" => [ @agent.id ] })
      @rule.update!(data: Workflow::HookAuthorization.stamp(@rule.data, @owner))
      @target = target(@owner)
      @contact = Contact.ensure(user: @owner, contact_user: users(:three))
    end

    teardown { ActiveJob::Base.queue_adapter = @adapter }

    test "only a new contact queues a job" do
      assert_enqueued_with(job: UserAddedJob, args: [ @contact.id ])
      assert_no_enqueued_jobs(only: UserAddedJob) do
        Contact.ensure(user: @owner, contact_user: users(:three))
      end
    end

    test "only the owner's direct subscription receives the contact once" do
      target(users(:two))
      target(@owner, disabled_context_ids: [ @rules.id ])
      target(@owner, parent: @target, context_ids: [ create_rule_container.id ])
      assert_difference -> { Workflow::Execution.count } => 1, -> { Comment.count } => 1 do
        2.times { UserAddedJob.perform_now(@contact.id) }
      end

      execution = Workflow::Execution.order(:id).last
      assert_equal @target.id, execution.chain.creative_id
      assert_equal @owner.id, execution.context["workspace_user_id"]
      assert_equal({ "id" => @contact.id, "user_id" => users(:three).id }, execution.context["contact"])
      message = Comment.find(execution.context.dig("invocation", "comment", "id"))
      assert_equal @owner.id, message.user_id
      assert_includes message.content, I18n.t("collavre.workflow.runtime.user_added", id: users(:three).id)
      @contact.destroy!
      assert_equal "permission_revoked", Workflow::Safety.new(execution).reason
    end

    test "other people's contacts and deleted contacts cannot trigger the rule" do
      other = Contact.ensure(user: users(:two), contact_user: users(:three))
      @contact.destroy!
      assert_no_difference "Workflow::Execution.count" do
        UserAddedJob.perform_now(other.id)
        UserAddedJob.perform_now(@contact.id)
      end
    end

    test "each directly subscribed target gets one delivery across retries" do
      second = target(@owner)
      assert_difference "Workflow::Execution.count", 2 do
        2.times { UserAddedJob.perform_now(@contact.id) }
      end
      assert_equal 1, second.comments.count
      assert_equal 1, @target.comments.count
    end

    test "a linked rule row with its own metadata counts as a subscription" do
      origin = create_workflow_creative(description: "Shared instruction", user: @owner)
      linked = Creative.create!(origin:, parent: @rules, user: @owner)
      linked.update!(data: @rule.data)
      @rule.destroy!

      assert_difference "Workflow::Execution.count", 1 do
        UserAddedJob.perform_now(@contact.id)
      end
      execution = Workflow::Execution.order(:id).last
      assert_equal linked.id, execution.rule_id
      assert_equal @target.id, execution.chain.creative_id
    end

    test "public conversations cannot receive contact events" do
      CreativeShare.create!(creative: @target, user: nil, shared_by: @owner, permission: :read)
      assert_no_difference "Workflow::Execution.count" do
        UserAddedJob.perform_now(@contact.id)
      end
    end

    test "a different saver or a human reader prevents delivery" do
      assert_no_difference "Workflow::Execution.count" do
        @rule.update!(data: Workflow::HookAuthorization.stamp(@rule.data, users(:two)))
        UserAddedJob.perform_now(@contact.id)
        @rule.update!(data: Workflow::HookAuthorization.stamp(@rule.data, @owner))
        CreativeShare.create!(creative: @target, user: users(:two), shared_by: @owner, permission: :read)
        UserAddedJob.perform_now(@contact.id)
      end
    end

    private

    def target(user, parent: nil, **data)
      creative = create_workflow_creative(description: "Contacts", user:, parent:,
        data: { context_ids: [ @rules.id ] }.merge(data).stringify_keys)
      CreativeShare.create!(creative:, user: @agent, shared_by: user, permission: :write)
      creative
    end
  end
end
