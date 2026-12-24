# frozen_string_literal: true

require "test_helper"

module Collavre
  module Search
    class HybridTest < ActiveSupport::TestCase
      setup do
        @user = users(:one)
        Current.user = @user
        @vector = [ 1.0 ] + Array.new(767, 0.0)
      end

      test "uses only loopback and degrades gracefully when Ollama is down" do
        client = Net::HTTP.new("127.0.0.1", 11434, nil)
        reply = Struct.new(:body) { def value = true }.new({ embeddings: [ @vector ] }.to_json)
        client.stub(:request, reply) do
          Net::HTTP.stub(:new, client) { assert_equal @vector, EmbeddingGemma.query("hello") }
        end
        Net::HTTP.stub(:new, ->(*) { raise Errno::ECONNREFUSED }) { assert_nil EmbeddingGemma.query("hello") }
      end

      test "only a configured PostgreSQL database enables hybrid search" do
        refute Hybrid.enabled?
      end

      test "indexed chunks match across boundaries but not across comments, context or stale text" do
        prepare_index
        reply("needle #{'x' * 1500} finish")
        reply("firstword")
        reply("secondword")
        EmbeddingGemma.stub(:query, nil) do
          assert_equal [ @child ], search("needle finish")
          assert_empty search("firstword secondword")
          assert_empty search("ancestorname")
          assert_empty search("%")
          assert_empty search(" ")
          SearchEntry.where.not(comment_id: nil).update_all(source_updated_at: nil)
          assert_empty search("needle")
        end
      end

      test "live visibility and subtree are applied before ranking on screen and in retrieval" do
        prepare_index
        secret = reply("privateword", private: true)
        outside = Creative.create!(user: @user, description: "outsideword")
        SourceIndexer.creative(outside.id)
        denied = Creative.create!(user: users(:two), description: "forbiddenword")
        SourceIndexer.creative(denied.id)
        ids = SearchEntry.where(comment_id: secret.id).or(SearchEntry.where(creative_id: [ denied.id, outside.id ]))
        embed(ids)
        EmbeddingGemma.stub(:query, @vector) do
          assert_empty search("privateword")
          assert_empty Hybrid.new(user: @user, scope: Creative.where(id: denied), query: "forbiddenword").call
          assert_empty screen("outsideword")
          assert_equal [ outside.id ], Tools::CreativeRetrievalService.new.call(query: "related").pluck(:id)
          secret.update_columns(private: false)
          assert_equal [ @child ], screen("related")
          SearchEntry.where(comment_id: secret.id).update_all(digest: "changed")
          assert_empty screen("related")
        end
      end

      test "title priority, semantic-only results and idempotent backfill" do
        prepare_index
        row = reply("other")
        entries = SearchEntry.where(comment_id: row.id)
        embed(entries)
        EmbeddingGemma.stub(:embed, ->(*) { flunk "already embedded" }) { EmbeddingBackfill.run(entries) }
        EmbeddingGemma.stub(:query, @vector) do
          assert_equal [ @child ], screen("another phrase")
          assert_equal [ @root, @child ], screen("ancestorname")
          assert_equal [ @child ], screen("childtitle")
        end
      end

      private

      def prepare_index
        db = SearchEntry.connection
        skip unless db.adapter_name == "PostgreSQL" && db.select_value("SELECT EXISTS (SELECT FROM pg_extension WHERE extname = 'vector')")

        @root = Creative.create!(user: @user, description: "ancestorname")
        @child = Creative.create!(user: @user, parent: @root, description: "childtitle")
        [ @root, @child ].each { |row| SourceIndexer.creative(row.id) }
        EmbeddingBackfill.run(SearchEntry.none)
      end

      def embed(entries)
        EmbeddingGemma.stub(:embed, ->(texts) { texts.map { @vector } }) { EmbeddingBackfill.run(entries) }
      end

      def reply(text, **options)
        row = @child.comments.create!(content: text, user: users(:two), skip_dispatch: true, **options)
        SourceIndexer.comment(row.id)
        row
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
