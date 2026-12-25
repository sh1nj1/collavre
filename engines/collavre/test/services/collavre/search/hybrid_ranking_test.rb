# frozen_string_literal: true

require "test_helper"

module Collavre
  module Search
    class HybridRankingTest < ActiveSupport::TestCase
      setup do
        @user = Current.user = users(:one)
        @root = Creative.create!(user: @user, description: "root")
        @title = Creative.create!(parent: @root, user: @user, description: "title")
        @both = Creative.create!(parent: @root, user: @user, description: "both", progress: 1.0)
        @related = Creative.create!(parent: @root, user: @user, description: "related")
      end

      test "short queries pin the title while longer queries favor overlap and deduplicate sources" do
        with_candidates do
          short = screen("two words")
          assert_equal [ @title, @both, @related ], short.creatives
          assert_equal short.creatives.map { |row| row.id.to_s }.to_set, short.allowed_creative_ids
          assert_equal [ @both, @title, @related ], screen("one two three four").creatives
        end
      end

      test "retrieval filters keyword and vector candidates and falls back when embedding fails" do
        service = Tools::CreativeRetrievalService.new
        with_candidates do
          assert_equal [ @both.id ], service.call(query: "two words", progress_min: 0.5).pluck(:id)
        end
        with_candidates(vector: nil) do
          assert_equal [ @title.id, @both.id ], service.call(query: "two words").pluck(:id)
        end
      end

      private

      def screen(query)
        Creatives::IndexQuery.new(user: @user, params: { id: @root.id, search: query }).call
      end

      # Only substitute PostgreSQL candidate results. Scope resolution, filtering,
      # fusion and final record loading run against the test database.
      def with_candidates(vector: [ 1.0 ])
        db = Creative.connection
        select = db.method(:select_all)
        candidates = lambda do |arel, *args, **options|
          sql = arel.respond_to?(:to_sql) ? arel.to_sql : arel.to_s
          comments = sql.include?("e.comment_id") || sql.include?("comment_id = comments.id")
          if sql.include?("collavre_search.gemma")
            rows = comments ? [ [ @both.id, 0.1 ] ] : [ [ @related.id, 0.2 ], [ @both.id, 0.3 ] ]
            ActiveRecord::Result.new(%w[id distance], rows)
          elsif sql.include?("LOWER(e.body)")
            ActiveRecord::Result.new([ "id" ], [ [ comments ? @both.id : @title.id ] ])
          else
            select.call(arel, *args, **options)
          end
        end
        Hybrid.stub(:enabled?, true) do
          EmbeddingGemma.stub(:query, vector) { db.stub(:select_all, candidates) { yield } }
        end
      end
    end
  end
end
