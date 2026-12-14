# frozen_string_literal: true

require "test_helper"

module Collavre
  module Quota
    class RerouteTest < ActiveSupport::TestCase
      include ActiveJob::TestHelper

      setup do
        @adapter = ActiveJob::Base.queue_adapter
        ActiveJob::Base.queue_adapter = :test
        @creative = Creative.create!(description: "Routing", user: users(:one))
        @comment = @creative.comments.create!(user: users(:one), content: "Please summarize", skip_dispatch: true)
        @task = Task.create!(name: "Turn", status: "running", agent: users(:ai_bot), creative: @creative, topic_id: @comment.topic_id,
                             trigger_event_name: "comment_created", trigger_event_payload: @comment.dispatch_payload)
        Recovery.suspend!(@task, ExceededError.new)
        @alternative = User.create!(email: "alternative@example.com", name: "Alternative", password: "password",
                                    llm_vendor: "google", llm_model: "gemini-2.0-flash", routing_expression: "true",
                                    searchable: true, endpoint_health_status: :online, endpoint_health_checked_at: Time.current)
        CreativeShare.create!(creative: @creative, user: @alternative, permission: "feedback")
        CreativeSharesCache.find_or_create_by!(creative_id: @creative.id, user_id: @alternative.id, permission: :feedback)
        @reroute = Reroute.new(@task)
      end

      teardown { ActiveJob::Base.queue_adapter = @adapter }

      test "routes the original comment once and fences the old resume" do
        assert_enqueued_with(job: AiAgentJob, args: ->(args) { args.first == @alternative.id && args.last.dig("comment", "id") == @comment.id && args.last.dig("resume_context", "reason") == "quota" }) do
          assert_equal :accepted, @reroute.call
        end
        assert @task.reload.cancelled?
        assert_nil Orchestration::TaskResumer.resume!(@task, now: 1.day.from_now)
        assert_equal :conflict, @reroute.call
        assert Recovery.blocked?(@task.agent.reload)
      end

      test "a quota suspension hands the request over without a click" do
        task = running_turn
        assert_enqueued_with(job: AiAgentJob, args: ->(args) { args.first == @alternative.id }) do
          Recovery.suspend!(task, ExceededError.new)
        end
        assert task.reload.cancelled?
        notices = @creative.comments.where(user_id: nil).pluck(:content)
        assert_includes notices, I18n.t("collavre.orchestration.suspension.rerouted",
                                        agent: task.agent.display_name, successor: @alternative.display_name)
        assert_equal 1, notices.count { |content| content.start_with?("⏸️") }
      end

      test "with automatic rerouting off the suspension waits for the button" do
        SystemSetting.create!(key: "routing_auto_reroute", value: "false")
        task = running_turn
        assert_enqueued_with(job: ResumeSuspendedTasksJob) { Recovery.suspend!(task, ExceededError.new) }
        assert task.reload.suspended?
        assert_no_enqueued_jobs only: AiAgentJob

        assert_equal :accepted, Reroute.new(task).call
        assert task.reload.cancelled?
      end

      test "a failed handover leaves the suspension announced and scheduled" do
        task = running_turn
        Reroute.stub(:new, ->(*) { raise "judge down" }) do
          assert_enqueued_with(job: ResumeSuspendedTasksJob) { Recovery.suspend!(task, ExceededError.new) }
        end
        assert task.reload.suspended?
        assert_equal 2, @creative.comments.where(user_id: nil).count { |notice| notice.content.start_with?("⏸️") }
      end

      test "no eligible alternative keeps the reservation" do
        @alternative.update!(quota_blocked_until: 1.hour.from_now)
        deadline = @task.resume_not_before
        assert_equal :conflict, @reroute.call
        assert @task.reload.suspended?
        assert_equal deadline, @task.resume_not_before
      end

      test "a rejected dispatch restores the original suspension" do
        SystemEvents::Dispatcher.stub(:dispatch, []) do
          assert_equal :conflict, @reroute.call
        end
        assert @task.reload.suspended?
      end

      test "stop during selection wins" do
        original = Orchestration::AgentOrchestrator.method(:prepare_selection)
        stop = lambda do |*args, **options|
          Task.find(@task.id).cancel_if_active!
          original.call(*args, **options)
        end
        Orchestration::AgentOrchestrator.stub(:prepare_selection, stop) do
          assert_equal :conflict, @reroute.call
        end
        assert @task.reload.cancelled?
      end

      test "an enqueue error preserves the scheduled retry" do
        SystemEvents::Dispatcher.stub(:dispatch, ->(*) { raise ActiveJob::EnqueueError }) do
          assert_equal :service_unavailable, @reroute.call
        end
        assert @task.reload.suspended?
      end

      test "forced mentions and merged turns stay with the original agent" do
        @task.trigger_event_payload["chat"]["mentioned_users"] = [ { "id" => @task.agent_id } ]
        assert_not Reroute.supported?(@task)
        @task.trigger_event_payload.delete("chat")
        @task.trigger_event_payload["merged_comment_ids"] = [ 42 ]
        assert_not Reroute.supported?(@task)
      end

      test "a previously assigned alternative is excluded even if online" do
        Task.create!(name: "Earlier turn", status: "cancelled", agent: @alternative,
                     trigger_event_name: "comment_created", trigger_event_payload: @comment.dispatch_payload.deep_stringify_keys)
        assert_equal :conflict, @reroute.call
        assert @task.reload.suspended?
      end

      test "edits cannot redirect the suspended request" do
        @comment.update_column(:content, "New request")
        assert_equal :conflict, @reroute.call
      end

      test "private triggers are never replayed" do
        @comment.update_column(:private, true)
        assert_equal :conflict, @reroute.call
      end

      private

      def running_turn
        comment = @creative.comments.create!(user: users(:one), content: "Please translate", skip_dispatch: true)
        Task.create!(name: "Turn", status: "running", agent: users(:ai_bot), creative: @creative, topic_id: comment.topic_id,
                     trigger_event_name: "comment_created", trigger_event_payload: comment.dispatch_payload)
      end
    end
  end
end
