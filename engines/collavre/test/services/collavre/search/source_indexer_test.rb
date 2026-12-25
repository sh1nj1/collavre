# frozen_string_literal: true

require "test_helper"

module Collavre
  module Search
    class SourceIndexerTest < ActiveSupport::TestCase
      setup do
        @previous_adapter = ActiveJob::Base.queue_adapter
        ActiveJob::Base.queue_adapter = :test
        @user = users(:one)
        Current.user = @user
        @root = Creative.create!(description: "<h1>Root title</h1>", user: @user)
        @middle = Creative.create!(description: "Middle title", user: @user, parent: @root)
        @leaf = Creative.create!(description: "Leaf title", user: @user, parent: @middle)
        @topic = @leaf.topics.create!(name: "Planning", user: @user)
      end

      teardown { ActiveJob::Base.queue_adapter = @previous_adapter }

      def comment(content, **attributes)
        @leaf.comments.create!(content: content, user: @user, topic: @topic, skip_dispatch: true, **attributes)
      end

      def authorless(content)
        @leaf.comments.create!(content: content, topic: @topic, skip_default_user: true, skip_dispatch: true)
      end

      def entries(source)
        key = source.is_a?(Creative) ? :creative_id : :comment_id
        SearchEntry.where(key => source.id).order(:chunk_index)
      end

      test "stores creative text with its two nearest ancestors as context" do
        child = Creative.create!(description: "<p>first</p><p>se<b>cond</b> A&amp;B</p>", user: @user, parent: @leaf)
        SourceIndexer.creative(child.id)

        entry = entries(child).sole
        assert_equal "first second A&B", entry.body
        assert_equal "Middle title > Leaf title", entry.context
        assert_equal child.reload.updated_at, entry.source_updated_at
      end

      test "stores comment text with its creative and topic as context" do
        row = comment("use <b>Array<String></b>\n\nnow", private: true)
        SourceIndexer.comment(row.id)

        entry = entries(row).sole
        assert_equal "use Array<String> now", entry.body
        assert_equal "Leaf title > Planning", entry.context
      end

      test "repeating the index keeps the same rows" do
        row = comment("a" * 3000)
        SourceIndexer.comment(row.id)
        before = entries(row).pluck(:id, :digest)
        SourceIndexer.comment(row.id)

        assert_equal 3, before.size
        assert_equal before, entries(row).pluck(:id, :digest)
      end

      test "an edit replaces text and removes chunks that are gone" do
        row = comment("a" * 3000)
        SourceIndexer.comment(row.id)
        row.update!(content: "short")
        SourceIndexer.comment(row.id)

        assert_equal [ "short" ], entries(row).pluck(:body)
      end

      test "a word on a chunk boundary stays whole in one chunk" do
        text = "#{'가' * 1295}identifier_x#{'나' * 1000}"

        assert(SourceText.chunks(text).any? { |chunk| chunk.include?("identifier_x") })
      end

      test "text up to one chunk length is not split" do
        assert_equal 1, SourceText.chunks("a" * 1400).size
        assert_equal 2, SourceText.chunks("a" * 1401).size
      end

      test "deleting a source removes its entries even without callbacks" do
        first = comment("one")
        second = comment("two")
        [ first, second ].each { |row| SourceIndexer.comment(row.id) }
        SourceIndexer.creative(@leaf.id)
        first.destroy!
        Comment.where(id: second.id).delete_all

        assert_empty SearchEntry.where(comment_id: [ first.id, second.id ])
        @leaf.destroy!
        assert_empty SearchEntry.where(creative_id: @leaf.id)
      end

      test "skips missing sources, linked shells and streaming placeholders" do
        shell = Creative.create!(origin: @leaf, parent: @root, user: @user)
        placeholder = comment(Comment::STREAMING_PLACEHOLDER_CONTENT)

        assert_no_difference -> { SearchEntry.count } do
          SourceIndexer.creative(-1)
          SourceIndexer.comment(-1)
          SourceIndexer.creative(shell.id)
          SourceIndexer.comment(placeholder.id)
        end
      end

      test "automatic comments without an author are not indexed" do
        rows = [ "⏳ waiting", "### GitHub: PR opened" ].map { |content| authorless(content) }
        rows.each { |row| index(row) }

        assert_empty SearchEntry.where(comment_id: rows)
        assert_empty StaleSources.ids("comment", limit: 10) & rows.map(&:id)
      end

      test "a summary that outlived its author is indexed" do
        row = authorless("merged summary")
        CommentSnapshot.create!(creative: @leaf, operation: "merge", comments_data: [ { id: 1 } ], result_comment: row)
        assert_includes StaleSources.ids("comment", limit: 10), row.id
        index(row)

        assert_equal "merged summary", entries(row).sole.body
      end

      test "a reply that is only a provider error is not indexed" do
        failed = comment("\n\n⚠️ AI Error: [IOError] connection reset")
        partial = comment("useful text\n\n⚠️ AI Error: [IOError] connection reset")
        [ failed, partial ].each { |row| index(row) }

        assert_empty entries(failed)
        assert_match(/useful text/, entries(partial).sole.body)
        assert_empty StaleSources.ids("comment", limit: 10) & [ failed.id, partial.id ]
      end

      test "a comment that stops being searchable loses its entries" do
        row = comment("hello")
        index(row)
        row.update!(content: "⚠️ AI Error: timeout")
        index(row)

        assert_empty entries(row)
      end

      test "a changed title marks its comments stale, a changed body does not" do
        row = comment("hello")
        title = "T" * SourceText::TITLE_LENGTH
        @leaf.update!(description: title)
        [ @leaf, row ].each { |source| index(source) }

        @leaf.update!(description: "#{title} more")
        index(@leaf)
        assert entries(row).sole.source_updated_at

        @leaf.update!(description: "Renamed")
        index(@leaf)
        assert_nil entries(row).sole.source_updated_at
      end

      test "a first title on a creative without text marks its comments stale" do
        row = comment("hello")
        @leaf.update!(description: '<img src="/a.png">')
        [ @leaf, row ].each { |source| index(source) }
        assert_equal "", entries(@leaf).sole.body

        @leaf.update!(description: "Now titled")
        index(@leaf)
        assert_nil entries(row).sole.source_updated_at
      end

      test "the first index of a creative marks comments indexed before it stale" do
        row = comment("hello")
        index(row)
        @leaf.update_columns(description: "Renamed before its first index")
        index(@leaf)

        assert_nil entries(row).sole.source_updated_at
      end

      test "a new source is visible as stale before its context is read" do
        row = comment("hello")
        seen = nil
        read = ->(*) { seen = entries(row).pluck(:chunk_index, :source_updated_at); "context" }
        SourceText.stub(:comment_context, read) { index(row) }

        assert_equal [ [ 0, nil ] ], seen
      end

      test "a source deleted while it is claimed is skipped" do
        relation = SearchEntry.where(comment_id: -1)
        Comment.stub(:exists?, true) do
          relation.stub(:insert_all, ->(*) { raise ActiveRecord::InvalidForeignKey }) do
            assert_not SourceIndexer.send(:claim, Comment, -1, relation)
          end
        end
      end

      def index(source)
        source.is_a?(Creative) ? SourceIndexer.creative(source.id) : SourceIndexer.comment(source.id)
      end
    end
  end
end
