# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/response_await_helper"

module Collavre
  module InboxNotices
    class PersonRequestTest < ActiveSupport::TestCase
      include ResponseAwaitHelper

      setup { setup_response_await }
      teardown { teardown_response_await }

      test "a turn a person asked for is a person's request" do
        assert PersonRequest.started?(@parent)
      end

      test "no task, a channel event and another agent's request are not" do
        refute PersonRequest.started?(nil)
        refute PersonRequest.started?(turn_for(users(:channel_bot)))
        refute PersonRequest.started?(turn_for(@child_agent))
      end

      test "a message an agent, a cron or a workflow wrote under a person's name is not" do
        %w[mcp_user_token cron workflow_start].each do |source|
          refute PersonRequest.started?(turn_for(@owner, authorship: CommentAuthorship.new(source: source))), source
        end
        assert PersonRequest.started?(turn_for(@owner, authorship: CommentAuthorship.new(source: "loop_manual_resume")))
      end

      test "an automatic loop instruction keeps the origin of the turn before it" do
        %w[loop_continue loop_retry loop_verification_failed].each do |source|
          by_person = turn_for(@owner, authorship: CommentAuthorship.new(source: source, source_task: @parent))
          by_workflow = turn_for(@owner, authorship: CommentAuthorship.new(
            source: source, source_task: turn_for(@owner, authorship: CommentAuthorship.new(source: "workflow_start"))
          ))

          assert PersonRequest.started?(by_person), source
          refute PersonRequest.started?(by_workflow), source
        end
      end

      test "a message written with a person's token does not take over the origin of the turn that wrote it" do
        task = turn_for(@owner, authorship: CommentAuthorship.new(source: "mcp_user_token", source_task: @parent))

        refute PersonRequest.started?(task)
      end

      test "a person's message merged into an agent's turn counts" do
        task = turn_for(@child_agent, payload: { "merged_comment_ids" => [ @request.id ] })

        assert PersonRequest.started?(task)
      end

      test "a deleted trigger falls back to nothing known" do
        task = turn_for(@child_agent)
        Comment.find(task.trigger_comment_id).delete

        refute PersonRequest.started?(task)
      end

      test "the turn that continues after delegation keeps the origin of the turn that delegated" do
        assert PersonRequest.started?(delegate_and_resume)

        @request.update_columns(user_id: users(:channel_bot).id)
        refute PersonRequest.started?(Task.find(continuation.id))
      end

      test "a continuation merged into a later turn keeps its origin" do
        resumed = delegate_and_resume
        later = turn_for(@child_agent, payload: { "merged_comment_ids" => [ resumed.trigger_comment_id ] })

        assert PersonRequest.started?(later)
      end

      test "a turn that continues itself ends the search" do
        task = turn_for(@child_agent)
        task.update_columns(trigger_event_payload: task.trigger_event_payload.merge("continued_task_id" => task.id))

        refute PersonRequest.started?(task)
      end

      private

      def turn_for(user, payload: {}, **attributes)
        comment = @home.comments.create!(creative: @creative, user: user, content: "Do it", skip_dispatch: true, **attributes)
        await_task(@parent_agent, @home, comment, payload: payload)
      end

      def delegate_and_resume
        instruction = delegate
        finish(@parent, "Waiting")
        finish(await_task(@child_agent, @work, instruction), "Answer")
        run_callbacks_now
        continuation
      end
    end
  end
end
