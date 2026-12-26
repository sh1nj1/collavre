# frozen_string_literal: true

require "test_helper"
require "turbo/broadcastable/test_helper"

module Collavre
  module Comments
    class AuthorshipBadgeTest < ActionDispatch::IntegrationTest
      include Engine.routes.url_helpers
      include ActiveJob::TestHelper
      include Turbo::Broadcastable::TestHelper

      setup do
        @user, @agent = users(:one), users(:ai_bot)
        @user.update!(locale: "en")
        @creative = Creative.create!(user: @user, description: "Badges")
        @topic = @creative.main_topic
        sign_in_as @user, password: "password"
      end

      test "the list labels each source and leaves other messages alone" do
        expected = {
          { source: "ai_merge", authored_by: @agent } => "Delegated · AI Bot",
          { source: "mcp_user_token" } => "Delegated",
          { source: "loop_continue" } => "Automatic · Loop continued",
          { source: "workflow_start" } => "Automatic · Workflow",
          { source: "cron", authored_by: @agent } => "Scheduled"
        }.to_h { |attributes, label| [ post_comment(**attributes), label ] }
        plain = post_comment

        get creative_comments_path(@creative, topic_id: @topic.id)

        assert_response :success
        expected.each { |comment, label| assert_select "#comment_#{comment.id} .comment-byline .authorship-label", text: label }
        assert_select "#comment_#{plain.id}"
        assert_select "#comment_#{plain.id} .authorship-label", count: 0
      end

      test "every source is labelled in both languages" do
        labels = %i[en ko].index_with do |locale|
          I18n.with_locale(locale) do
            CommentAuthorship::SOURCES.map { |source| badge(post_comment(source: source)) }
          end
        end

        labels.each_value { |values| values.each { |value| assert_no_match(/translation missing/i, value) } }
        labels[:en].zip(labels[:ko]).each { |en, ko| assert_not_equal en, ko }
        assert_includes labels[:ko], "자동 · 루프 계속"
      end

      test "a longer list reads authorships and authors in the same number of queries" do
        post_comment(source: "ai_merge", authored_by: @agent)
        few = authorship_queries
        5.times { post_comment(source: "ai_merge", authored_by: @agent) }

        assert_equal 1, few
        assert_equal few, authorship_queries
      end

      test "older messages load with their badges" do
        older = post_comment(source: "cron")
        newest = post_comment

        get creative_comments_path(@creative, topic_id: @topic.id, before_id: newest.id)

        assert_select "#comment_#{older.id} .authorship-label", text: /Scheduled/
      end

      test "a message appended in real time already has its badge" do
        broadcasts = capture_turbo_stream_broadcasts(Collavre::CommentsChannel.broadcasting_for(@creative)) do
          perform_enqueued_jobs(only: Turbo::Streams::ActionBroadcastJob) { post_comment(source: "loop_retry") }
        end

        appended = broadcasts.select { |stream| stream["action"] == "append" }
        assert_equal 1, appended.size
        assert_equal 1, appended.first.to_html.scan("authorship-label").size
      end

      test "a streaming render does not read authorship" do
        comment = Comment.find(post_comment(source: "cron").id)

        html = ApplicationController.render(partial: "collavre/comments/comment", locals: { comment: comment, streaming: true })

        assert_not comment.association(:authorship).loaded?
        assert_not_includes html, "authorship-label"
      end

      private

      def post_comment(**authorship)
        @creative.comments.create!(user: @user, topic: @topic, content: "Text", skip_dispatch: true,
          authorship: (CommentAuthorship.new(**authorship) if authorship.any?))
      end

      def badge(comment)
        html = ApplicationController.render(partial: "collavre/comments/authorship_badge", locals: { authorship: comment.authorship })
        Nokogiri::HTML.fragment(html).text.squish
      end

      def authorship_queries
        count = 0
        callback = ->(*, payload) { count += 1 if payload[:sql].match?(/\ASELECT .*FROM "comment_authorships"/m) }
        ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
          get creative_comments_path(@creative, topic_id: @topic.id)
        end
        count
      end
    end
  end
end
