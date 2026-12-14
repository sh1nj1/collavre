# frozen_string_literal: true

require "test_helper"

module Collavre
  module AiAgent
    class SubTopicRevisionTest < ActiveSupport::TestCase
      setup do
        @agent = users(:two)
        @user = users(:one)
        @creative = Creative.create!(description: "Plan", user: @user)
        parent = @creative.main_topic(fallback_user: @user)
        @anchor = @creative.comments.create!(content: "Draft", user: @agent, topic: parent, skip_dispatch: true)
        @topic = @creative.topics.create!(name: "Discuss", user: @user, parent_topic: parent, anchor_comment: @anchor)
        @request = @creative.comments.create!(content: "Clarify", user: @user, topic: @topic, skip_dispatch: true)
        @task = Task.create!(name: "Discuss", status: "running", agent: @agent, creative: @creative,
                             topic_id: @topic.id, trigger_comment_id: @request.id)
      end

      test "an ordinary follow-up can opt into a versioned edit and keep its own reply" do
        placeholder = @creative.comments.create!(content: "Thinking", user: @agent, topic: @topic, task: @task)
        result = ResponseFinalizer.new(task: @task, agent: @agent, original_comment: @request,
          reply_comment: placeholder, response_content: revision).finalize

        assert_equal "Done", result.reload.content
        assert_equal @topic, result.topic
        assert_equal "New\nbody", @anchor.reload.content
        assert_equal [ "Draft", "New\nbody" ], @anchor.comment_versions.order(:version_number).pluck(:content)
        assert_equal @request.id, @anchor.comment_versions.order(:version_number).last.review_comment_id
        assert_equal 1, @task.task_actions.where(action_type: "review_updated").count
      end

      test "questions keep source context but reject even a previously valid revision" do
        text = revision
        @request.update!(review_type: :question, quoted_comment: @anchor)

        assert_includes prompt, "Draft"
        assert_not_includes prompt, "revise-source"
        assert_equal "Answer", apply("Answer")
        assert_equal I18n.t("collavre.ai_agent.sub_topic.revision_skipped"), apply(text)
        assert_equal "Draft", @anchor.reload.content
        assert_empty @anchor.comment_versions
      end

      test "deleting a revised source locks child topics before clearing the selected version" do
        assert_equal "Done", apply(revision)
        assert_predicate @anchor.reload, :selected_version_id?
        statements = []
        capture = ->(*args) { statements << args.last[:sql] }
        ActiveSupport::Notifications.subscribed(capture, "sql.active_record") { @anchor.destroy! }

        lock = statements.index { |sql| sql.match?(/SELECT .*topics.*anchor_comment_id.*ORDER BY/i) }
        update = statements.index { |sql| sql.match?(/UPDATE .*comments.*selected_version_id/i) }
        assert_operator lock, :<, update
        assert_nil @topic.reload.anchor_comment_id
      end

      test "delegated replies use the same opt-in format" do
        @task.update!(status: "delegated")
        service = Object.new
        service.define_singleton_method(:link_reply) { |**| nil }
        service.define_singleton_method(:finalize) { |**| nil }
        result = TaskReplyService.new(topic: @topic, current_user: @user, text: revision, requested_task_id: @task.id,
          agent_resolver: ->(*) { @agent }, task_claimer: ->(*) { @task }, claim_service: service).call
        assert_equal "Done", result.comment.content
        assert_equal "New\nbody", @anchor.reload.content
      end

      test "only the first closing line separates the source from a multiline reply" do
        reply = "Done\r\n<!-- end-source -->\r\nMore"
        assert_equal reply, apply(revision.gsub("\n", "\r\n").sub("Done", reply))
        assert_equal "New\r\nbody", @anchor.reload.content
      end

      test "a long incomplete block is returned unchanged" do
        text = revision.split("\n").first + "\n" + ("line\n" * 20_000)
        assert_equal text, apply(text)
        assert_empty @anchor.comment_versions
      end

      test "discussion, examples and incomplete revisions never change the source" do
        [ "Answer", "Example\n#{revision}", revision.delete_suffix("Done"), revision.sub("New\nbody", " ") ].each do |text|
          assert_equal text, apply(text)
        end
        assert_equal "Draft", @anchor.reload.content
      end

      test "refuses stale, private, moved or foreign sources even with an earlier marker" do
        text = revision
        [ { content: "Newer" }, { user_id: @user.id }, { private: true }, { topic_id: @topic.id } ].each do |change|
          old = @anchor.attributes.symbolize_keys.slice(*change.keys)
          @anchor.update_columns(change)
          assert_equal I18n.t("collavre.ai_agent.sub_topic.revision_skipped"), apply(text)
          @anchor.update_columns(old)
        end
        assert_empty @anchor.comment_versions
      end

      test "a re-anchored turn revises against the comment it was delivered, not the one it was created for" do
        stale = revision
        @request = @creative.comments.create!(content: "Newer ask", user: @user, topic: @topic, skip_dispatch: true)
        @task.update!(trigger_event_payload: { "comment" => { "id" => @request.id } })

        assert_not_equal @request.id, @task.reload.trigger_comment_id
        assert_equal I18n.t("collavre.ai_agent.sub_topic.revision_skipped"), apply(stale)
        assert_equal "Done", apply(revision)
        assert_equal "New\nbody", @anchor.reload.content
        assert_equal @request.id, @anchor.comment_versions.order(:version_number).last.review_comment_id
      end

      test "only the author sees instructions for a complete public source outside explicit review" do
        assert_not_includes prompt(@user), "revise-source"
        @request.update_columns(private: true)
        assert_not_includes prompt, "revise-source"
        @request.update_columns(private: false, quoted_comment_id: @anchor.id)
        assert_not_includes prompt, "revise-source"
        @request.update_columns(quoted_comment_id: nil)
        @anchor.update_columns(content: "a" * (SubTopicContext::MESSAGE_LIMIT + 1))
        assert_not_includes prompt, "revise-source"
      end

      private

      def prompt(agent = @agent)
        SubTopicContext.prepend_to("Clarify", @request, agent)
      end

      def revision
        marker = prompt[/<!-- revise-source:[a-f0-9]+ -->/]
        assert marker
        "#{marker}\nNew\nbody\n<!-- end-source -->\nDone"
      end

      def apply(text)
        SubTopicRevision.apply(text, task: @task, agent: @agent)
      end
    end
  end
end
