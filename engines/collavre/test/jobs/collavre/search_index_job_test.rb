# frozen_string_literal: true

require "test_helper"

module Collavre
  class SearchIndexJobTest < ActiveJob::TestCase
    setup do
      @previous_adapter = ActiveJob::Base.queue_adapter
      ActiveJob::Base.queue_adapter = :test
      @user = users(:one)
      Current.user = @user
      SearchEntry.delete_all
      @creative = Creative.create!(description: "Original", user: @user)
      @topic = @creative.topics.create!(name: "Plan", user: @user)
      @comment = @creative.comments.create!(content: "hello", user: @user, topic: @topic, skip_dispatch: true)
    end

    teardown { ActiveJob::Base.queue_adapter = @previous_adapter }

    def index_jobs = perform_enqueued_jobs(only: SearchIndexJob)

    def drain
      SearchIndexSweepJob.perform_now
      perform_enqueued_jobs(only: SearchIndexSweepJob) while enqueued_jobs.any? { |job| job["job_class"] == SearchIndexSweepJob.name }
    end

    def context_of(comment) = SearchEntry.find_by(comment_id: comment.id).context

    test "creates and edits reach the index" do
      index_jobs
      @creative.update!(description: "Edited")
      @comment.update!(content: "bye")
      index_jobs

      assert_equal "Edited", SearchEntry.find_by(creative_id: @creative.id).body
      assert_equal "bye", SearchEntry.find_by(comment_id: @comment.id).body
    end

    test "a streamed reply is indexed when its final text is saved" do
      reply = @creative.comments.create!(content: "...", user: @user, topic: @topic, skip_dispatch: true)
      reply.update_column(:content, "final")
      reply.content_will_change!
      reply.update!(content: "final")
      index_jobs

      assert_equal "final", SearchEntry.find_by(comment_id: reply.id).body
    end

    test "changes that do not affect search text queue nothing" do
      index_jobs
      assert_no_enqueued_jobs(only: SearchIndexJob) do
        @creative.update!(progress: 1.0)
        @topic.update!(position: 9)
        @comment.update!(resend_count: 1)
      end
    end

    test "gaining or losing an author reaches the index" do
      index_jobs
      @comment.update!(user: nil)
      index_jobs
      assert_not SearchEntry.exists?(comment_id: @comment.id)

      @comment.update!(user: @user)
      index_jobs
      assert SearchEntry.exists?(comment_id: @comment.id)
    end

    test "a rolled back change queues nothing later" do
      index_jobs
      assert_no_enqueued_jobs(only: SearchIndexJob) do
        Topic.transaction(requires_new: true) do
          @topic.update!(name: "Discarded")
          raise ActiveRecord::Rollback
        end
        @topic.reload.update!(position: 9)
      end
    end

    test "renaming a creative or topic refreshes context through the sweep" do
      child = Creative.create!(description: "Child", user: @user, parent: @creative)
      index_jobs
      @creative.update!(description: "Renamed")
      @topic.update!(name: "Review")
      index_jobs
      drain

      assert_equal "Renamed > Review", context_of(@comment)
      assert_equal "Renamed", SearchEntry.find_by(creative_id: child.id).context
    end

    test "a rename the sweep indexes before its own job still refreshes context" do
      index_jobs
      @creative.update!(description: "Renamed")
      drain
      index_jobs
      drain

      assert_equal "Renamed > Plan", context_of(@comment)
    end

    test "moving a topic refreshes its comments" do
      index_jobs
      target = Creative.create!(description: "Target", user: @user)
      Topics::TopicMove.new(topic: @topic, target_creative: target).call
      index_jobs
      drain

      assert_equal "Target > Plan", context_of(@comment)
    end

    test "the sweep fills missing entries in batches and then finds nothing" do
      clear_enqueued_jobs
      stub_batch(1) { drain }

      assert SearchEntry.exists?(creative_id: @creative.id)
      assert SearchEntry.exists?(comment_id: @comment.id)
      assert_empty Search::StaleSources.ids("comment", limit: 10)
      # A parent indexed after its child marks the child for one more pass.
      drain
      assert_empty Search::StaleSources.ids("creative", limit: 10)
    end

    test "the sweep repairs a write that skipped callbacks" do
      drain
      Comment.where(id: @comment.id).update_all(content: "patched", updated_at: 1.minute.from_now)
      drain

      assert_equal "patched", SearchEntry.find_by(comment_id: @comment.id).body
    end

    test "one failing source does not stop the sweep" do
      original = Search::SourceIndexer.method(:comment)
      other = @creative.comments.create!(content: "other", user: @user, topic: @topic, skip_dispatch: true)
      failing = ->(id) { id == other.id ? raise("broken") : original.call(id) }
      Search::SourceIndexer.stub(:comment, failing) { drain }

      assert SearchEntry.exists?(comment_id: @comment.id)
      assert_not SearchEntry.exists?(comment_id: other.id)
    end

    test "the index is ready only after the sweep has covered creatives and comments" do
      clear_enqueued_jobs
      SearchIndexSweepJob.perform_now
      assert_not Search::IndexReadiness.ready?

      stub_batch(1) { SearchIndexSweepJob.perform_now("comment") }
      assert_not Search::IndexReadiness.ready?

      drain
      assert Search::IndexReadiness.ready?
    end

    test "the index is not ready while a source has never been indexed" do
      original = Search::SourceText.method(:comment)
      failing = ->(comment) { comment.id == @comment.id ? raise("broken") : original.call(comment) }
      Search::SourceText.stub(:comment, failing) { drain }
      assert SearchEntry.exists?(comment_id: @comment.id)
      assert_not Search::IndexReadiness.ready?

      SearchEntry.where(comment_id: @comment.id).delete_all
      Search::SourceIndexer.stub(:comment, ->(_id) { raise "broken" }) { drain }
      assert_not Search::IndexReadiness.ready?

      drain
      assert Search::IndexReadiness.ready?
    end

    test "a sweep does not turn search back on after an operator turned it off" do
      SystemSetting.create!(key: Search::IndexReadiness::KEY, value: "false")
      drain
      assert_not Search::IndexReadiness.ready?
    end

    test "unknown kinds are rejected" do
      assert_raises(ArgumentError) { SearchIndexJob.new.perform("user", 1) }
      assert_raises(ArgumentError) { Search::StaleSources.ids("user", limit: 1) }
    end

    test "the sweep is scheduled in every environment that runs recurring jobs" do
      config = YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)
      %w[production desktop development].each do |env|
        entry = config.fetch(env).fetch("search_index_sweep")
        assert_equal "Collavre::SearchIndexSweepJob", entry["class"]
        assert Fugit.parse(entry["schedule"]).is_a?(Fugit::Cron)
      end
    end

    private

    def stub_batch(size)
      original = SearchIndexSweepJob::BATCH_SIZE
      silence_warnings { SearchIndexSweepJob.const_set(:BATCH_SIZE, size) }
      yield
    ensure
      silence_warnings { SearchIndexSweepJob.const_set(:BATCH_SIZE, original) }
    end
  end
end
