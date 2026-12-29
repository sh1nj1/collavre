# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/workflow_creative_helper"

module Collavre
  module Workflow
    class PreDispatchHooksTest < ActiveSupport::TestCase
      include WorkflowCreativeHelper

      setup do
        @agent = users(:ai_bot)
        @container = create_rule_container
        @target = create_workflow_creative(description: "Work", data: { "context_ids" => [ @container.id ] })
        @topic = Topic.create!(creative: @target, name: "Turns", user: users(:one))
        @comment = @target.comments.create!(content: "Please deploy to production", user: users(:one),
                                            topic: @topic, skip_dispatch: true)
        @task = Task.create!(name: "Turn", status: "running", agent: @agent, creative: @target, topic_id: @topic.id,
                             trigger_event_name: "comment_created", trigger_event_payload: trigger)
      end

      test "a turn without context rules is allowed and nothing is recorded" do
        lone = create_workflow_creative(description: "No context")

        outcome = hooks(creative: lone).call

        assert_equal PreDispatchOutcome.allow, outcome
        assert_equal 0, actions.count
      end

      test "a block rule renders its reason and stops evaluating later rules" do
        context_rule = rule("context", { "content" => "Agent {{ agent.name }} on task {{ task.id }}" })
        block = rule("block", { "reason" => "No deploys from {{ topic.id }}" })
        later = rule("ask", { "reason" => "never asked" })

        outcome = hooks.call

        assert outcome.block?
        assert_equal [ { rule_id: block.id, reason: "No deploys from #{@topic.id}" } ], outcome.reasons
        assert_equal [ { rule_id: context_rule.id, content: "Agent #{@agent.name} on task #{@task.id}" } ], outcome.contexts
        assert_equal [ context_rule.id, block.id ], outcome.rule_ids
        assert_not_includes actions.map { |action| action.payload["rule_id"] }, later.id

        recorded = action_for(block)
        assert_equal({ "rule_id" => block.id, "comment_id" => @comment.id, "event" => "pre_routing", "decision" => "block",
                       "content_digest" => Digest::SHA256.hexdigest(@comment.content) }, recorded.payload)
        assert_equal "done", recorded.status
        assert_equal "allow", action_for(context_rule).payload["decision"]
        assert_nil action_for(context_rule).result["additional_context"]
      end

      test "every matching rule is evaluated in priority order when nothing blocks" do
        first = rule("context", { "content" => "First" })
        skipped = rule("block")
        save(skipped, skipped.data["workflow_rule"].merge("when" => { "body_contains" => [ "never present" ] }))
        ask = rule("ask")
        second = rule("context", { "content" => "Second" })
        create_workflow_rule(parent: @container, event: "comment_created", sequence: 99)

        outcome = hooks.call

        assert outcome.ask?
        assert_empty outcome.reasons
        assert_equal [ "First", "Second" ], outcome.contexts.map { |entry| entry[:content] }
        assert_equal [ first.id, ask.id, second.id ], outcome.rule_ids
      end

      test "a rule whose template fails to render is recorded as an error and skipped" do
        broken = rule("block", { "reason" => "{{ comment.missing_field }}" })

        outcome = hooks.call

        assert_equal "allow", outcome.decision
        assert_empty outcome.rule_ids
        recorded = actions.sole
        assert_equal broken.id, recorded.payload["rule_id"]
        assert_equal "error", recorded.payload["decision"]
        assert_equal "failed", recorded.status
      end

      test "an unvouched rule is never evaluated, not even its judge" do
        judged = rule("block")
        save(judged, judged.data["workflow_rule"].merge("when" => { "judge" => judge_config }))
        judged.update!(data: judged.data.except(HookAuthorization::KEY))

        Judge.stub(:new, ->(*) { flunk "judge must not run" }) do
          assert_equal "allow", hooks.call.decision
        end
        assert_equal 0, actions.count
      end

      test "a rule vouched for by someone without admin on the turn's creative does not run" do
        outsider = users(:two)
        CreativeShare.create!(creative: @container, user: outsider, permission: :admin, shared_by: users(:one))
        rule("block", user: outsider)

        assert_equal "allow", hooks.call.decision
      end

      test "a turn without a creative or a comment still evaluates nothing" do
        rule("block")

        assert_equal "allow", hooks(creative: nil).call.decision
      end

      test "the context describes the turn and falls back to the trigger comment" do
        context = hooks.context

        assert_equal "pre_routing", context["event_name"]
        assert_equal @comment.id, context.dig("comment", "id")
        assert_equal @topic.id, context.dig("comment", "topic_id")
        assert_equal @target.id, context.dig("creative", "id")
        assert_equal @topic.id, context.dig("topic", "id")
        assert_equal @agent.name, context.dig("agent", "name")
        assert_equal @task.id, context.dig("task", "id")
        assert_equal "agent_turn", SystemEvents::Envelope.in(context).source

        dispatched = trigger
        Comment.where(id: @comment.id).update_all(content: "Edited after dispatch")
        edited = PreDispatchHooks.new(task: @task, agent: @agent, context: dispatched, creative: @target)
        assert_equal "Please deploy to production", edited.trigger_content, "the rules judge the text that is sent"
        assert_equal Digest::SHA256.hexdigest("Please deploy to production"), edited.content_digest

        @comment.destroy!
        fallback = hooks.context
        assert_equal "Please deploy to production", fallback.dig("comment", "content")
        assert_nil PreDispatchHooks.new(task: @task, agent: @agent, context: nil, creative: nil).context["comment"]
      end

      test "comments coalesced into the turn are judged and digested with the anchor" do
        absorbed = @target.comments.create!(content: "token sk-live-123", user: users(:one), topic: @topic,
                                            skip_dispatch: true)
        block = rule("block", { "reason" => "Secret" })
        save(block, block.data["workflow_rule"].merge("when" => { "body_contains" => [ "sk-live" ] }))
        coalesced = trigger.merge(Orchestration::TaskCoalescer::PAYLOAD_KEY => [ absorbed.id, @comment.id ])

        hooks = PreDispatchHooks.new(task: @task, agent: @agent, context: coalesced, creative: @target)

        assert hooks.call.block?, "a secret in an absorbed comment blocks the turn"
        expected = AiAgent::ClaudeChannelAdapter.trigger_content(coalesced, @agent)
        assert_equal expected, hooks.trigger_content, "the rules judge the text the agent is handed"
        assert_includes hooks.trigger_content, "Please deploy to production"

        digest = hooks.content_digest
        absorbed.update_column(:content, "edited while pending")
        edited = PreDispatchHooks.new(task: @task, agent: @agent, context: coalesced, creative: @target)
        assert_not_equal digest, edited.content_digest, "editing an absorbed comment invalidates an approval"
      end

      test "an awaited answer is judged and digested with the trigger in the agent's language" do
        block = rule("block", { "reason" => "Secret" })
        save(block, block.data["workflow_rule"].merge("when" => { "body_contains" => [ "sk-live" ] }))
        resumed = lambda do |answer|
          context = trigger.merge(Orchestration::ResponseContext::KEY => { "content" => answer, "instruction" => "Research" })
          PreDispatchHooks.new(task: @task, agent: @agent, context: context, creative: @target)
        end
        answered = resumed.call("token sk-live-123")

        assert answered.call.block?, "a secret in the awaited answer blocks the turn"
        expected = AiAgent::ClaudeChannelAdapter.trigger_content(answered.instance_variable_get(:@trigger), @agent)
        assert_equal expected, answered.trigger_content
        assert_not_equal answered.content_digest, resumed.call("Another answer").content_digest
        assert_equal answered.content_digest, I18n.with_locale(:ko) { resumed.call("token sk-live-123").content_digest }
      end

      test "a routed workflow's source message is judged with the instruction" do
        block = rule("block", { "reason" => "Secret" })
        save(block, block.data["workflow_rule"].merge("when" => { "body_contains" => [ "sk-live" ] }))
        with_source = ->(text, _context, _agent) { "Original: token sk-live-123\n\n#{text}" }

        SourceMessage.stub(:prepend_to, with_source) do
          hooks = self.hooks

          assert hooks.call.block?, "a secret in the routed source message blocks the turn"
          assert_equal AiAgent::ClaudeChannelAdapter.trigger_content(trigger, @agent), hooks.trigger_content
        end
      end

      test "a review turn judges and digests the reviewed message" do
        reviewed = @target.comments.create!(content: "token sk-live-123", user: @agent, topic: @topic,
                                            skip_dispatch: true)
        @comment.update_column(:quoted_comment_id, reviewed.id)
        block = rule("block", { "reason" => "Secret" })
        save(block, block.data["workflow_rule"].merge("when" => { "body_contains" => [ "sk-live" ] }))

        hooks = self.hooks

        assert hooks.call.block?, "a secret in the reviewed message blocks the turn"
        assert_includes hooks.trigger_content, "Original message:\ntoken sk-live-123"
        assert_includes hooks.trigger_content, "Please deploy to production"

        digest = hooks.content_digest
        reviewed.update_column(:content, "edited while pending")
        assert_not_equal digest, self.hooks.content_digest, "editing the reviewed message invalidates an approval"
      end

      test "a failure while resolving rules allows the turn" do
        rule("block")

        Resolver.stub(:new, ->(*) { raise "db down" }) do
          assert_equal PreDispatchOutcome.allow, hooks.call
        end
      end

      test "a failure while recording does not change the decision" do
        rule("block")

        outcome = @task.task_actions.stub(:create!, ->(*) { raise "db down" }) { hooks.call }

        assert outcome.block?
      end

      test "a signed block stops dispatch before matching or arbitration and leaves the comment intact" do
        block = rule("block")
        save(block, block.data["workflow_rule"].merge("when" => { "body_contains" => [ "deploy" ] }))
        Orchestration::Matcher.stub(:new, ->(*) { flunk "must not select agents" }) do
          assert_no_difference "Task.count" do
            assert_empty Orchestration::AgentOrchestrator.dispatch("comment_created", @comment.dispatch_payload)
          end
        end
        assert_equal "Please deploy to production", @comment.reload.content
        log = ActivityLog.find_by!(activity: "routing_decision", comment_id: @comment.id).log
        assert_equal "filtered", log["outcome"]
        assert_equal block.id, log["rule_id"]
        assert_equal "pre_routing", block.reload.data.dig("workflow_rule", "on")
      end

      test "a Liquid block never treats a pending task as nil during routing" do
        block = rule("block")
        save(block, block.data["workflow_rule"].merge("when" => { "liquid" => "task.id == nil" }))

        assert_not PreRoutingHooks.new(trigger).blocked?
        assert_not hooks.call.block?
      end

      test "a task lookup defers the whole rule to delivery without suppressing a real block" do
        block = rule("block")
        expression = "{% assign current = task %}{% if current.id == #{@task.id} %}true{% endif %}"
        save(block, block.data["workflow_rule"].merge("when" => { "liquid" => expression }))
        routing = PreRoutingHooks.new(trigger)

        assert_not routing.blocked?
        assert_nil routing.receipt
        assert hooks.call.block?
      end

      test "a comment condition mentioning task in a string still blocks before routing" do
        block = rule("block")
        save(block, block.data["workflow_rule"].merge("when" => { "liquid" => "comment.content != 'task'" }))

        assert PreRoutingHooks.new(trigger).blocked?
      end

      test "dry runs leave the comment alone and dispatch folds it without a separate notice" do
        rule("block", { "reason" => "Blocked in {{ topic.id }}" })
        assert_no_difference "Comment.count" do
          assert_empty Orchestration::AgentOrchestrator.select("comment_created", @comment.dispatch_payload)
          assert_not @comment.reload.routing_blocked?
          assert_empty Orchestration::AgentOrchestrator.dispatch("comment_created", @comment.dispatch_payload)
        end
        assert_equal "Blocked in #{@topic.id}", @comment.reload.routing_block_reason
      end

      test "drop runs only at ingestion, with authorization, and fails open" do
        drop = rule("drop")
        assert PreRoutingHooks.new(trigger).drop?
        routing = PreRoutingHooks.new(trigger)
        assert_not routing.blocked?
        assert_nil routing.receipt
        assert_equal PreDispatchOutcome.allow, hooks.call
        Resolver.stub(:new, ->(*) { raise "read failed" }) { assert_not PreRoutingHooks.new(trigger).drop? }
        drop.update!(data: drop.data.except(HookAuthorization::KEY))
        assert_not PreRoutingHooks.new(trigger).drop?
      end

      test "blocked comments leave history and merged triggers while other messages remain" do
        rule("block")
        routing = PreRoutingHooks.new(trigger)
        assert routing.blocked?
        routing.commit!
        assert_equal "", @comment.reload.routing_block_reason
        other = @target.comments.create!(topic: @topic, user: users(:one), content: "kept", skip_dispatch: true)
        next_comment = @target.comments.create!(topic: @topic, user: users(:one), content: "next", skip_dispatch: true)
        payload = next_comment.dispatch_payload.deep_stringify_keys
        builder = AiAgent::MessageBuilder.new(agent: @agent, context: payload)
        assert_equal [ other.id ], builder.send(:chat_history_scope, @target.id).ids
        assert_equal [ other.id ], AiAgent::MergedTriggerComments.in_turn([ @comment.id, other.id ], payload).ids
      end

      test "a broken reason template does not undo the block or post a notice" do
        rule("block", { "reason" => "{{ missing_field }}" })
        assert_no_difference "Comment.count" do
          assert_empty Orchestration::AgentOrchestrator.dispatch("comment_created", @comment.dispatch_payload)
        end
        assert_equal "", @comment.reload.routing_block_reason
      end

      test "a stale decision cannot mark an edited message" do
        payload = trigger
        @comment.update!(content: "changed")
        assert_not RoutingBlock.apply(payload, "stale")
        assert_not @comment.reload.routing_blocked?
      end

      test "an unauthorized block cannot run a judge or stop routing" do
        block = rule("block")
        block.update!(data: block.data.except(HookAuthorization::KEY))
        assert_not PreRoutingHooks.new(trigger).blocked?
      end

      test "private agent tool messages use the delivery from_ai value for Liquid blocks" do
        entry = rule("block")
        save(entry, entry.data["workflow_rule"].merge("when" => { "liquid" => "comment.from_ai == true" }))
        @agent.update!(searchable: false)
        CreativeShare.create!(creative: @target, user: @agent, permission: :feedback, shared_by: users(:one))
        destination = @target.topics.create!(name: "Destination", user: users(:one))

        result = Current.set(user: @agent, agent_turn: { user: users(:one), task: @task }) do
          Tools::TopicMessageCreateService.new.call(topic_id: destination.id, content: "Please deploy")
        end

        assert_equal false, Comment.find(result[:id]).dispatch_payload.dig(:comment, :from_ai)
        logs = ActivityLog.where(activity: "routing_decision", comment_id: result[:id])
        assert_not logs.any? { |record| record.log["outcome"] == "filtered" }
      end

      test "agent topic messages judge once across self-route validation and dispatch" do
        entry = rule("block")
        save(entry, entry.data["workflow_rule"].merge("when" => { "judge" => judge_config }))
        CreativeShare.create!(creative: @target, user: @agent, permission: :feedback, shared_by: users(:one))
        destination = @target.topics.create!(name: "Destination", user: users(:one))
        calls = 0
        judge = ->(*, **) { calls += 1; Struct.new(:pass?).new(true) }

        Current.set(user: @agent, agent_turn: { user: nil, task: @task }) do
          Judge.stub(:new, judge) do
            Tools::TopicMessageCreateService.new.call(topic_id: destination.id, content: "Please deploy")
          end
        end

        assert_equal 1, calls
        assert_equal 1, ActivityLog.where(activity: "routing_decision", comment_id: destination.comments.first.id).count
      end

      test "selection reuses negative answers only for unchanged inputs in the same request" do
        entry = rule("block")
        payload = entry.data["workflow_rule"].merge("when" => { "judge" => judge_config })
        save(entry, payload)
        judgments = {}
        answer = Struct.new(:pass?)
        Judge.stub(:new, answer.new(false)) do
          assert_not PreRoutingHooks.new(trigger, judgments: judgments).blocked?
        end

        Judge.stub(:new, answer.new(true)) do
          assert_not PreRoutingHooks.new(trigger, judgments: judgments).blocked?
          assert PreRoutingHooks.new(trigger).blocked?
          edited = trigger
          edited["comment"]["content"] = "Changed"
          assert PreRoutingHooks.new(edited, judgments: judgments).blocked?
          save(entry, payload.deep_merge("when" => { "judge" => { "pass_if" => { "risky" => "NO" } } }))
          assert PreRoutingHooks.new(trigger, judgments: judgments).blocked?
        end
      end

      test "a routing judge runs once and the selected agent renders context at delivery" do
        entry = rule("context", { "content" => "Hello {{ agent.name }}" })
        save(entry, entry.data["workflow_rule"].merge("when" => { "judge" => judge_config }))
        rule("ask")
        payload = @comment.dispatch_payload.deep_stringify_keys
        routing = PreRoutingHooks.new(payload)
        Judge.stub(:new, Struct.new(:pass?).new(true)) { assert_not routing.blocked? }
        payload[PreRoutingHooks::KEY] = routing.receipt
        Judge.stub(:new, ->(*) { flunk "must reuse the routing judgment" }) do
          outcome = PreDispatchHooks.new(task: @task, agent: @agent, context: payload, creative: @target).call
          assert outcome.ask?
          assert_equal "Hello #{@agent.name}", outcome.contexts.first[:content]
        end
      end

      test "an A2A handoff reuses the ask judgment when delivery adds comment metadata" do
        entry = rule("ask")
        save(entry, entry.data["workflow_rule"].merge("when" => { "judge" => judge_config }))
        payload = trigger
        routing = PreRoutingHooks.new(payload)
        Judge.stub(:new, Struct.new(:pass?).new(true)) { assert_not routing.blocked? }
        payload[PreRoutingHooks::KEY] = routing.receipt

        Judge.stub(:new, ->(*) { flunk "must reuse the A2A judgment" }) do
          assert PreDispatchHooks.new(task: @task, agent: @agent, context: payload, creative: @target).call.ask?
        end
      end

      test "a changed trigger or forged receipt cannot bypass delivery checks" do
        block = rule("block")
        save(block, block.data["workflow_rule"].merge("when" => { "body_contains" => [ "changed" ] }))
        payload = @comment.dispatch_payload.deep_stringify_keys
        routing = PreRoutingHooks.new(payload)
        assert_not routing.blocked?
        payload[PreRoutingHooks::KEY] = routing.receipt
        payload["comment"]["content"] = "changed"
        assert PreDispatchHooks.new(task: @task, agent: @agent, context: payload, creative: @target).call.block?
        assert_empty PreRoutingHooks.matches(PreRoutingHooks::KEY => "bogus")
      end

      test "a failed audit write cannot undo a block and a resolver failure fails open" do
        rule("block")
        hooks = PreRoutingHooks.new(trigger)
        assert hooks.blocked?
        ActivityLog.stub(:create!, ->(*) { raise "write failed" }) { hooks.commit! }
        Resolver.stub(:new, ->(*) { raise "read failed" }) { assert_not PreRoutingHooks.new(trigger).blocked? }
      end

      private

      def hooks(creative: @target)
        PreDispatchHooks.new(task: @task, agent: @agent, context: trigger, creative: creative)
      end

      def trigger
        { "comment" => { "id" => @comment.id, "content" => @comment.content, "user_id" => users(:one).id },
          "creative" => { "id" => @target.id }, "topic" => { "id" => @topic.id } }
      end

      def action_for(rule)
        actions.detect { |action| action.payload["rule_id"] == rule.id } || flunk("no action for rule #{rule.id}")
      end

      def actions
        @task.task_actions.where(action_type: PreDispatchHooks::ACTION_TYPE)
      end

      def rule(type, handler = {}, user: users(:one))
        @sequence = (@sequence || 0) + 1
        created = create_workflow_rule(parent: @container, event: "pre_routing", sequence: @sequence,
                                       handler: { "type" => type }.merge(handler))
        save(created, created.data["workflow_rule"], user: user)
        created
      end

      # Saves the payload as an admin would through RuleSettings.
      def save(rule, payload, user: users(:one))
        rule.update!(data: HookAuthorization.stamp(rule.data.merge("workflow_rule" => payload), user))
      end

      def judge_config
        { "questions" => { "risky" => { "type" => "choice", "instructions" => "Risky?",
                                         "options" => { "YES" => "yes", "NO" => "no" } } },
          "pass_if" => { "risky" => "YES" } }
      end
    end
  end
end
