# frozen_string_literal: true

require "test_helper"
require_relative "../../support/response_await_helper"

module Collavre
  class ResponseCallbackJobTest < ActiveSupport::TestCase
    include ResponseAwaitHelper

    setup { setup_response_await }
    teardown { teardown_response_await }

    test "the parent resumes in its own topic with the child's answer" do
      instruction = delegate
      finish(@parent, "Waiting for research")
      child = await_task(@child_agent, @work, instruction)
      reply = finish(child, "Option B is best")
      run_callbacks_now

      resumed = continuation
      assert_equal [ @parent_agent.id, @home.id, @creative.id ], [ resumed.agent_id, resumed.topic_id, resumed.creative_id ]
      assert_equal "a2a_response", resumed.trigger_event_name
      assert_equal @owner.id, resumed.trigger_event_payload["workspace_user_id"]
      data = resumed.trigger_event_payload["response_callback"]
      assert_equal [ "done", child.id, reply.id, "Option B is best" ], data.values_at("status", "task_id", "comment_id", "content")
      assert_equal "Research the options", data["instruction"]
      assert_equal @child_agent.id, data["agent_id"], "screening trusts the answer by who wrote it"
      assert_equal data, the_await.result
      assert_equal "pending", the_await.status, "open until the continuation starts"
      assert_enqueued_with(job: AiAgentJob, args: [ resumed ])
      notice = Comment.find(resumed.trigger_comment_id)
      assert_equal @home.id, notice.topic_id
      assert_includes notice.content, @child_agent.display_name
    end

    test "the automatic notice about the finished delegation notifies nobody" do
      child = await_task(@child_agent, @work, delegate)
      finish(child, "Option B is best")
      finish(@parent, "Waiting for research")
      clear_enqueued_jobs
      ResponseCallbackJob.perform_now(the_await.id)

      assert continuation
      assert_no_enqueued_jobs(only: CommentNotificationJob)
    end

    test "a child that finishes first is kept until the parent's turn ends" do
      child = await_task(@child_agent, @work, delegate)
      reply = finish(child, "Early answer")
      run_callbacks_now
      assert_nil continuation
      assert_equal "Early answer", the_await.result["content"]

      reply.update!(content: "Edited afterwards")
      finish(@parent, "Waiting")
      run_callbacks_now
      assert_equal "Early answer", continuation.trigger_event_payload.dig("response_callback", "content")
    end

    test "repeated delivery creates one continuation" do
      child = await_task(@child_agent, @work, delegate)
      finish(@parent)
      finish(child, "Answer")
      run_callbacks_now
      assert_no_difference([ "Task.count", "Comment.count" ]) do
        ResponseCallbackJob.perform_now(the_await.id)
        ResponseAwaitSweepJob.perform_now
      end
    end

    test "a coalesced instruction is answered by the surviving task" do
      instruction = delegate
      later = @work.comments.create!(creative: @creative, user: @owner, content: "Also this", skip_dispatch: true)
      child = await_task(@child_agent, @work, later, payload: { "merged_comment_ids" => [ instruction.id ] })
      finish(@parent)
      finish(child, "Both answered")
      run_callbacks_now
      assert_equal "Both answered", continuation.trigger_event_payload.dig("response_callback", "content")
    end

    test "an instruction read by a turn already running is answered by that turn" do
      earlier = @work.comments.create!(creative: @creative, user: @owner, content: "Earlier", skip_dispatch: true)
      child = await_task(@child_agent, @work, earlier)
      instruction = delegate
      # Refused in another process, so `child` is stale.
      assert Orchestration::DeliveryRecord.claim_drop!(Task.find(child.id), instruction.id)
      finish(@parent)
      finish(child, "Covers both")
      run_callbacks_now
      assert_equal "Covers both", continuation.trigger_event_payload.dig("response_callback", "content")
    end

    test "a running turn that never reached its provider leaves the instruction to the restored dispatch" do
      earlier = @work.comments.create!(creative: @creative, user: @owner, content: "Earlier", skip_dispatch: true)
      child = await_task(@child_agent, @work, earlier)
      instruction = delegate
      finish(@parent)
      assert Orchestration::DeliveryRecord.claim_drop!(child, instruction.id)
      Orchestration::DeliveryRecord.mark_handoff_failed!(child)
      finish(child)
      run_callbacks_now
      ResponseAwaitSweepJob.perform_now
      assert_nil the_await.result
      assert_nil continuation
    end

    test "a child that delegates further answers only when its own continuation finishes" do
      child = await_task(@child_agent, @work, delegate)
      grandchild_agent = await_agent("Grandchild")
      deep = @creative.topics.create!(name: "Deep", user: @owner, primary_agent: grandchild_agent)
      Current.user = @child_agent
      Current.agent_turn = { user: @owner, task: child }
      second = Comment.find(post_message(topic_id: deep.id, await_response: true)[:comment_id])
      finish(@parent)
      finish(child, "I asked someone else")
      run_callbacks_now
      assert_nil continuation
      assert_nil the_await.result

      finish(await_task(grandchild_agent, deep, second), "Raw data")
      run_callbacks_now
      middle = continuation(Orchestration::ResponseAwait.for_task(child))
      middle.update!(status: "running", trigger_event_payload: Orchestration::ExecutionFence.stamp(middle.trigger_event_payload))
      finish(middle, "Analysed result")
      run_callbacks_now
      assert_equal "Analysed result", continuation.trigger_event_payload.dig("response_callback", "content")
    end

    test "a child whose own continuation needed a login answers with the replayed turn" do
      child = await_task(@child_agent, @work, delegate)
      deep = @creative.topics.create!(name: "Deep", user: @owner, primary_agent: await_agent("Grandchild"))
      Current.user = @child_agent
      Current.agent_turn = { user: @owner, task: child }
      second = Comment.find(post_message(topic_id: deep.id, await_response: true)[:comment_id])
      finish(@parent)
      finish(child, "I asked someone else")
      finish(await_task(deep.primary_agent, deep, second), "Raw data")
      run_callbacks_now
      middle = continuation(Orchestration::ResponseAwait.for_task(child))
      replay_payload = middle.trigger_event_payload
      middle.update!(trigger_event_payload: Orchestration::ExecutionFence.stamp(replay_payload.merge("engine_login" => { "engine" => "codex" })))
      finish(middle, "Please sign in")
      run_callbacks_now
      assert_nil continuation

      notice = Comment.find(middle.trigger_comment_id)
      finish(await_task(@child_agent, @work, notice, payload: replay_payload), "Analysed after login")
      run_callbacks_now
      assert_equal "Analysed after login", continuation.trigger_event_payload.dig("response_callback", "content")
    end

    test "a done child without a final answer still resumes the parent and says so" do
      child = await_task(@child_agent, @work, delegate)
      finish(@parent)
      finish(child)
      run_callbacks_now
      data = continuation.trigger_event_payload["response_callback"]
      assert_equal "done", data["status"]
      assert_nil data["content"]
    end

    test "an answer the parent agent may not read is not handed over" do
      child = await_task(@child_agent, @work, delegate)
      finish(@parent)
      reply = finish(child, "Secret")
      reply.update_columns(creative_id: Creative.create!(description: "Elsewhere", user: users(:two)).id)
      run_callbacks_now
      assert_nil continuation.trigger_event_payload.dig("response_callback", "content")
    end

    test "a login prompt keeps waiting for the replayed turn" do
      instruction = delegate
      finish(@parent)
      child = await_task(@child_agent, @work, instruction, payload: { "engine_login" => { "engine" => "codex" } })
      finish(child, "Please sign in")
      run_callbacks_now
      assert_nil continuation

      finish(await_task(@child_agent, @work, instruction), "After login")
      run_callbacks_now
      assert_equal "After login", continuation.trigger_event_payload.dig("response_callback", "content")
    end

    test "failed and cancelled turns do not resume the parent" do
      %w[failed cancelled escalated].each do |status|
        instruction = delegate
        child = await_task(@child_agent, @work, instruction)
        @parent.update_columns(status: "done")
        assert_no_enqueued_jobs(only: ResponseCallbackJob) { finish(child, "Partial", status: status) }
        ResponseAwaitSweepJob.perform_now
        assert_nil continuation, status
        @parent = await_task(@parent_agent, @home, @request)
        Current.agent_turn = { user: @owner, task: @parent }
      end
    end

    test "a parent that lost access or did not finish is not resumed" do
      child = await_task(@child_agent, @work, delegate)
      finish(child, "Answer")
      finish(@parent, status: "failed")
      run_callbacks_now
      assert_nil continuation

      @parent.update_columns(status: "done")
      CreativeShare.where(creative: @creative, user: @parent_agent).destroy_all
      ResponseAwaitSweepJob.perform_now
      assert_nil continuation
    end

    test "a Claude Channel reply resumes the parent" do
      child = await_task(@child_agent, @work, delegate)
      finish(@parent)
      answer = @work.comments.create!(creative: @creative, user: @child_agent, content: "From the session", skip_dispatch: true)
      service = AiAgent::TaskClaimService.new
      service.link_reply(task: child, comment: answer)
      service.finalize(agent: @child_agent, task: child, comment: answer)
      run_callbacks_now
      assert_equal "From the session", continuation.trigger_event_payload.dig("response_callback", "content")
    end

    test "an unrelated finished turn enqueues nothing" do
      delegate
      other = @work.comments.create!(creative: @creative, user: @owner, content: "Other", skip_dispatch: true)
      assert_no_enqueued_jobs(only: ResponseCallbackJob) { finish(await_task(@child_agent, @work, other), "Unrelated") }
    end

    test "finding the awaits of a finished turn does not grow with unrelated open awaits" do
      other = @work.comments.create!(creative: @creative, user: @owner, content: "Other", skip_dispatch: true)
      finished = await_task(@child_agent, @work, other, status: "done")
      open_await = lambda do
        await_task(@parent_agent, @home, @request).task_actions.create!(action_type: "response_awaited", status: "pending",
          payload: { "comment_id" => other.id + 1_000, "absorbed_by_task_ids" => [ other.id + 1_000 ] })
      end
      cost = lambda do
        loaded = 0
        count = ->(*, payload) { loaded += payload[:record_count] if payload[:class_name] == "Collavre::TaskAction" }
        queries = 0
        ActiveSupport::Notifications.subscribed(->(*) { queries += 1 }, "sql.active_record") do
          ActiveSupport::Notifications.subscribed(count, "instantiation.active_record") do
            assert_empty Orchestration::ResponseAwait.settled_by(finished)
          end
        end
        [ queries, loaded ]
      end

      open_await.call
      baseline = cost.call
      3.times { open_await.call }
      assert_equal baseline, cost.call
      assert_equal 0, baseline.last
    end

    test "the sweep recovers a lost enqueue without failing the finished turn" do
      child = await_task(@child_agent, @work, delegate)
      ResponseCallbackJob.stub(:perform_later, ->(*) { raise "Queue unavailable" }) do
        finish(@parent)
        finish(child, "Recovered")
      end
      assert child.reload.done?
      ResponseAwaitSweepJob.perform_now
      assert_equal "Recovered", continuation.trigger_event_payload.dig("response_callback", "content")
    end

    test "the sweep recovers the answer of a running turn that read the instruction" do
      earlier = @work.comments.create!(creative: @creative, user: @owner, content: "Earlier", skip_dispatch: true)
      child = await_task(@child_agent, @work, earlier)
      assert Orchestration::DeliveryRecord.claim_drop!(Task.find(child.id), delegate.id)
      ResponseCallbackJob.stub(:perform_later, ->(*) { raise "Queue unavailable" }) do
        finish(@parent)
        finish(child, "Covers both")
      end
      ResponseAwaitSweepJob.perform_now
      assert_equal "Covers both", continuation.trigger_event_payload.dig("response_callback", "content")
    end

    test "a waiter cancelled at promotion leaves the answer to the turn that read its instruction" do
      child, waiter = turn_that_read_a_waiting_instruction
      Orchestration::AgentOrchestrator.dequeue_next_for_topic(@work.id, @creative.id)
      assert_equal "cancelled", waiter.reload.status
      ResponseAwaitSweepJob.perform_now
      assert_equal [ child.id, "Covers both" ], continuation.trigger_event_payload["response_callback"].values_at("task_id", "content")
    end

    test "a waiter promoted onto a newer comment does not answer for the instruction it lost" do
      newer = nil
      child, waiter = turn_that_read_a_waiting_instruction do
        newer = @work.comments.create!(creative: @creative, user: @owner, content: "Newer", skip_dispatch: true)
      end
      Orchestration::AgentOrchestrator.dequeue_next_for_topic(@work.id, @creative.id)
      assert_equal newer.id, waiter.reload.trigger_event_payload.dig("comment", "id")
      finish(waiter, "About the newer comment")
      run_callbacks_now
      assert_equal [ child.id, "Covers both" ], continuation.trigger_event_payload["response_callback"].values_at("task_id", "content")
    end

    test "the sweep dispatches a claimed continuation again until it starts" do
      child = await_task(@child_agent, @work, delegate)
      finish(@parent)
      finish(child, "Answer")
      run_callbacks_now
      resumed = continuation
      assert resumed.pending?

      # The worker died between claiming the continuation and enqueueing it.
      clear_enqueued_jobs
      assert_no_difference([ "Task.count", "Comment.count" ]) { ResponseAwaitSweepJob.perform_now }
      assert_enqueued_with(job: AiAgentJob, args: [ resumed ])

      resumed.update!(status: "running")
      clear_enqueued_jobs
      assert_no_enqueued_jobs(only: AiAgentJob) { ResponseAwaitSweepJob.perform_now }
      assert_equal "done", the_await.status
      assert_empty Orchestration::ResponseAwait.open
    end

    test "the sweep isolates failures and skips awaits past the window" do
      delegate
      attempted = []
      ResponseCallbackJob.stub(:perform_now, ->(id) { attempted << id; raise "boom" }) { ResponseAwaitSweepJob.perform_now }
      assert_equal [ the_await.id ], attempted

      the_await.update_columns(created_at: (Orchestration::ResponseAwait::WINDOW + 1.day).ago)
      ResponseCallbackJob.stub(:perform_now, ->(*) { flunk "Expired await was retried" }) { ResponseAwaitSweepJob.perform_now }
    end

    test "missing records are ignored" do
      assert_nothing_raised { ResponseCallbackJob.perform_now(-1) }
      delegate
      @parent.update_columns(topic_id: nil)
      assert_no_difference("Task.count") { ResponseCallbackJob.perform_now(the_await.id) }
    end

    test "the continuation belongs to the parent's event chain and usage requester" do
      child = await_task(@child_agent, @work, delegate)
      finish(@parent)
      finish(child, "Answer")
      run_callbacks_now
      assert_equal SystemEvents::Envelope.in(@parent.trigger_event_payload).id, continuation.event_causation_id
      assert_equal [ @owner.id ], continuation.usage_attribution["requester_ids"]
    end

    test "the continuation keeps its own turn and its anchor while queued" do
      child = await_task(@child_agent, @work, delegate)
      finish(@parent)
      blocker = await_task(@parent_agent, @home, @request)
      finish(child, "Answer")
      run_callbacks_now
      resumed = continuation
      assert resumed.queued?
      later = @home.comments.create!(creative: @creative, user: @owner, content: "New message", skip_dispatch: true)
      waiter = await_task(@parent_agent, @home, later, status: "queued")
      Orchestration::TaskCoalescer.coalesce!(waiter)
      assert resumed.reload.queued?

      anchor = resumed.trigger_event_payload.dig("comment", "id")
      finish(blocker)
      Orchestration::AgentOrchestrator.dequeue_next_for_topic(@home.id, @creative.id)
      assert resumed.reload.pending?
      assert_equal anchor, resumed.trigger_event_payload.dig("comment", "id")
    end

    test "a keep loop turn hands the loop to its continuation" do
      start_loop("keep")
      child = await_task(@child_agent, @work, delegate)
      finish(@parent, "Waiting [STATUS: BLOCKED]")
      finish(child, "Answer")
      run_callbacks_now
      assert_equal({ "comment_id" => @request.id, "generation" => 1 }, continuation.trigger_event_payload[KeepLoop::CONTINUATION_KEY])
      assert @parent.reload.trigger_event_payload[KeepLoop::CONTINUED_KEY]
    end

    test "a keep loop pauses for the awaited answer instead of starting another iteration" do
      start_loop("keep")
      child = await_task(@child_agent, @work, delegate)
      finish(@parent, "Waiting [STATUS: CONTINUE]")
      TriggerLoopCheckJob.perform_now(@parent.id)

      paused = LoopState.read(@creative.reload, topic: @home.id)
      assert_equal [ "awaiting_user", @request.id, 0 ], paused.values_at("state", "current_comment_id", "current_iteration")
      assert_equal I18n.t("collavre.trigger_loop.awaiting_response"), @home.comments.order(:id).last.content

      finish(child, "Answer")
      run_callbacks_now
      assert_equal "running", LoopState.read(@creative.reload, topic: @home.id)["state"]
      assert_equal @request.id, continuation.trigger_event_payload.dig(KeepLoop::CONTINUATION_KEY, "comment_id")
      assert_no_difference("Comment.count") { TriggerLoopCheckJob.perform_now(@parent.id) }
    end

    test "a drop loop, which no continuation resumes, is not paused for an awaited answer" do
      start_loop(nil)
      delegate
      finish(@parent, "Waiting [STATUS: BLOCKED]")
      TriggerLoopCheckJob.perform_now(@parent.id)
      assert_equal I18n.t("collavre.trigger_loop.awaiting_user", iteration: 0), @home.comments.order(:id).last.content
    end

    test "every environment schedules the sweep" do
      YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true).each do |environment, jobs|
        next unless jobs.key?("async_approval_recovery")

        assert_equal "Collavre::ResponseAwaitSweepJob", jobs.dig("response_await_recovery", "class"), environment
      end
    end

    test "open awaits have a supporting index" do
      assert ActiveRecord::Base.connection.index_exists?(:task_actions, :task_id, name: "index_task_actions_on_open_response_awaits")
    end

    private

    def start_loop(source)
      seed_loop!(@creative, TriggerLoopConfig.build(
        @home.id, source: source, agent_id: @parent_agent.id, start_comment_id: @request.id,
                  current_comment_id: @request.id, cooldown_seconds: 0, control_version: 1
      ))
      payload = @parent.trigger_event_payload.deep_dup
      payload["comment"]["keep_loop_generation"] = 1
      @parent.update_columns(trigger_event_payload: payload)
    end

    # The instruction was parked first, then read as history by the running turn.
    def turn_that_read_a_waiting_instruction
      earlier = @work.comments.create!(creative: @creative, user: @owner, content: "Earlier", skip_dispatch: true)
      child = await_task(@child_agent, @work, earlier)
      instruction = delegate
      waiter = Task.find_by!(trigger_comment_id: instruction.id, status: "queued")
      child.update!(trigger_event_payload: child.trigger_event_payload.merge(Orchestration::DeliveryRecord::KEY => [ instruction.id ]))
      yield if block_given?
      finish(@parent)
      finish(child, "Covers both")
      [ child, waiter ]
    end
  end
end
