# frozen_string_literal: true

require_relative "test_helper"
require "rake"

module CollavreEmbedding
  class SemanticSearchTest < ActiveSupport::TestCase
    include EmbeddingTestHelper

    setup do
      db = Collavre::SearchEntry.connection
      skip unless db.adapter_name == "PostgreSQL" && db.select_value("SELECT EXISTS (SELECT FROM pg_extension WHERE extname = 'vector')")

      @user = Collavre::Current.user = users(:one)
      @root = Collavre::Creative.create!(user: @user, description: "ancestorname")
      @child = Collavre::Creative.create!(user: @user, parent: @root, description: "childtitle")
      [ @root, @child ].each { |row| Collavre::Search::SourceIndexer.creative(row.id) }
      Collavre::SystemSetting.create!(key: Collavre::Search::IndexReadiness::KEY, value: "true")
      stub_embeddings
    end

    test "the rake task embeds entries and search then finds them by meaning" do
      with_ollama do
        assert_empty search("related")
        assert_not_requested :post, "#{URL}/api/embed"
        Rake.with_application do
          Rake::Task.define_task(:environment)
          load Engine.root.join("lib/tasks/collavre_embedding.rake")
          Rake::Task["collavre_embedding:backfill"].invoke
        end
        assert_equal "halfvec(768)", embedding_type
        assert_equal [ @root, @child ], search("related")
      end
      with_ollama(nil) { assert_empty search("related") }
    end

    test "results are ordered by distance, limited, and leave out distant text" do
      with_ollama do
        embed(@child, VECTOR)
        embed(@root, [ 0.8, 0.6 ] + Array.new(766, 0.0))
        assert_equal [ @child, @root ], search("related")
        assert_equal [ @child.id ], SemanticRanker.new.rank("related", sources, limit: 1)
        assert_equal [ @child.id, @root.id ], SemanticRanker.new.rank("related", sources, limit: nil)

        embed(@root, [ 0.0, 1.0 ] + Array.new(766, 0.0))
        assert_equal [ @child ], search("related")
      end
    end

    test "private and changed comments are not matched by meaning" do
      reply = @child.comments.create!(content: "secret", user: users(:two), private: true, skip_dispatch: true)
      Collavre::Search::SourceIndexer.comment(reply.id)
      entries = Collavre::SearchEntry.where(comment_id: reply.id)
      with_ollama do
        Backfill.run(entries)
        assert_empty search("related")
        reply.update_columns(private: false)
        assert_equal [ @child ], search("related")
        entries.update_all(digest: "changed")
        assert_empty search("related")
      end
    end

    test "backfill skips embedded entries and converts older vectors in place" do
      entries = Collavre::SearchEntry.where(creative_id: @child.id)
      with_ollama do
        Backfill.run(entries)
        Collavre::SearchEntry.connection.execute(<<~SQL)
          ALTER TABLE collavre_search.gemma ALTER COLUMN embedding TYPE vector(768) USING embedding::vector(768)
        SQL
        Backfill.run(entries)
        assert_requested :post, "#{URL}/api/embed", times: 1
        assert_equal "halfvec(768)", embedding_type
        assert_equal [ @child ], search("related")
      end
    end

    private

    def embed(creative, vector)
      stub_embeddings(vector)
      entries = Collavre::SearchEntry.where(creative_id: creative.id)
      entries.update_all(digest: vector.hash.to_s)
      Backfill.run(entries)
      stub_embeddings
    end

    def sources
      [ Collavre::Creative.where(id: [ @root.id, @child.id ]).joins("JOIN search_entries e ON e.creative_id = creatives.id") ]
    end

    def search(query)
      Collavre::Creatives::IndexQuery.new(user: @user, params: { id: @root.id, search: query }).call.creatives
    end

    def embedding_type
      Collavre::SearchEntry.connection.select_value(<<~SQL)
        SELECT format_type(atttypid, atttypmod) FROM pg_attribute
        WHERE attrelid = 'collavre_search.gemma'::regclass AND attname = 'embedding'
      SQL
    end
  end
end
