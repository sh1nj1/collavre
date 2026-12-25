# frozen_string_literal: true

require "test_helper"
require_relative "../../../support/fake_semantic_provider"

module Collavre
  module Search
    class HybridTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        Current.user = @user
      end

      test "keyword search needs PostgreSQL and a finished index but no semantic provider" do
        refute Hybrid.enabled?
        prepare_index
        assert Hybrid.enabled?
        without_semantics { assert_equal [ @child ], screen("childtitle") }
      end

      test "short queries put the first matching title ahead of semantic matches" do
        prepare_index
        with_semantics do
          assert_equal [ @child, @root ], screen("childtitle")
          assert_equal [ @root, @child ], screen("ancestorname")
        end
      end

      test "screen keeps progress filters when hybrid search is enabled" do
        prepare_index
        @child.update!(progress: 1.0)
        params = { id: @root.id, search: "childtitle", min_progress: "0.5" }
        assert_equal [ @child ], Creatives::IndexQuery.new(user: @user, params: params).call.creatives
        params[:max_progress] = "0.9"
        assert_empty Creatives::IndexQuery.new(user: @user, params: params).call.creatives
      end

      test "indexed chunks match across boundaries but not across comments, context or stale text" do
        prepare_index
        reply("needle #{'x' * 1500} finish")
        reply("firstword")
        reply("secondword")
        without_semantics do
          assert_equal [ @child ], search("needle finish")
          assert_empty search("firstword secondword")
          assert_empty search("ancestorname")
          assert_empty search("%")
          assert_empty search(" ")
        end
      end

      test "changes that leave the text alone keep it searchable before reindexing" do
        prepare_index
        row = reply("needle")
        @child.update!(progress: 0.5)
        row.touch
        @root.update!(description: "renamedancestor")
        SourceIndexer.creative(@root.id)
        assert_nil SearchEntry.find_by(creative_id: @child.id).source_updated_at

        without_semantics do
          assert_equal [ @child ], search("childtitle")
          assert_equal [ @child ], screen("childtitle")
          assert_equal [ @child ], screen("needle")
        end
      end

      test "retrieval filters apply before the result limit" do
        prepare_index
        label = Label.create!(value: "picked", owner: @user, creative: @root)
        fillers = Array.new(Hybrid::LIMIT) { Creative.create!(user: @user, description: "sharedword") }
        parent = Creative.create!(user: @user, description: "sharedword ranked below the fillers")
        nested = Creative.create!(user: @user, parent: parent, description: "nested", progress: 0.7)
        Tag.create!(creative_id: nested.id, label: label)
        [ *fillers, parent ].each { |creative| SourceIndexer.creative(creative.id) }
        Creative.where(id: fillers).update_all(updated_at: 2.days.ago)

        without_semantics do
          assert_not_includes retrieve, parent.id
          assert_equal [ parent.id ], retrieve(tags: "picked")
          assert_equal [ parent.id ], retrieve(progress_min: 0.5)
          assert_equal [ parent.id ], retrieve(progress_min: 0.5, progress_max: 0.9)
          assert_equal [ parent.id ], retrieve(updated_since: 1.day.ago.iso8601)
          assert_empty retrieve(tags: "missing")
        end

        SearchEntry.where(creative_id: [ *fillers, parent ]).update_all(body: "unrelated")
        with_semantics(among: [ *fillers, parent ].map(&:id)) do
          assert_not_includes retrieve, parent.id
          assert_equal [ parent.id ], retrieve(tags: "picked")
        end
      end

      test "live visibility and subtree are applied before ranking on screen and in retrieval" do
        prepare_index
        secret = reply("privateword", private: true)
        outside = Creative.create!(user: @user, description: "outsideword")
        SourceIndexer.creative(outside.id)
        denied = Creative.create!(user: users(:two), description: "forbiddenword")
        SourceIndexer.creative(denied.id)
        with_semantics do
          assert_empty Hybrid.new(user: @user, scope: Creative.where(id: denied), query: "forbiddenword").call
          assert_equal [ outside.id ], Hybrid.new(user: @user, scope: Creative.where(id: outside), query: "other").call.map(&:id)
          assert_not_includes screen("outsideword").map(&:id), outside.id
          assert_not_includes Tools::CreativeRetrievalService.new.call(query: "related").pluck(:id), denied.id
        end
        # A chat only the author may read reaches neither candidate list.
        without_semantics { assert_empty search("privateword") }
        seen = offered_comment_ids
        assert_not_includes seen, secret.id
        secret.update_columns(private: false)
        without_semantics { assert_equal [ @child ], search("privateword") }
        assert_includes offered_comment_ids, secret.id
      end

      private

      def prepare_index
        skip unless SearchEntry.connection.adapter_name == "PostgreSQL"

        @root = Creative.create!(user: @user, description: "ancestorname")
        @child = Creative.create!(user: @user, parent: @root, description: "childtitle")
        [ @root, @child ].each { |row| SourceIndexer.creative(row.id) }
        SystemSetting.create!(key: IndexReadiness::KEY, value: "true")
      end

      def without_semantics(&block) = SemanticProvider.stub(:current, nil, &block)

      # Ranks every readable source it is offered, creatives first.
      def with_semantics(among: Creative.select(:id), &block)
        provider = FakeSemanticProvider.new do |sources|
          sources.flat_map { |rows| rows.where(id: among).distinct.pluck("creatives.id").sort }
        end
        SemanticProvider.stub(:current, provider, &block)
      end

      def offered_comment_ids
        ids = nil
        provider = FakeSemanticProvider.new { |sources| ids = sources.last.pluck("e.comment_id"); [] }
        SemanticProvider.stub(:current, provider) { search("anything") }
        ids
      end

      def reply(text, **options)
        row = @child.comments.create!(content: text, user: users(:two), skip_dispatch: true, **options)
        SourceIndexer.comment(row.id)
        row
      end

      def retrieve(**filters)
        Tools::CreativeRetrievalService.new.call(query: "sharedword", **filters).pluck(:id)
      end

      def search(query)
        Hybrid.new(user: @user, scope: Creative.where(id: @child), query: query).call
      end

      def screen(query)
        Creatives::IndexQuery.new(user: @user, params: { id: @root.id, search: query }).call.creatives
      end
    end
  end
end
