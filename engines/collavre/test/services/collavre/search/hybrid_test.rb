# frozen_string_literal: true

require "test_helper"
require "rake"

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

      test "embed_search task enables search and embeds indexed entries" do
        prepare_index(enable: false)
        refute Hybrid.enabled?
        Rake.with_application do
          Rake::Task.define_task(:environment)
          load Collavre::Engine.root.join("lib/tasks/search_embeddings.rake")
          EmbeddingGemma.stub(:embed, ->(texts) { texts.map { @vector } }) do
            Rake::Task["collavre:embed_search"].invoke
          end
        end
        assert Hybrid.enabled?
        assert_equal "halfvec(768)", embedding_type
        EmbeddingGemma.stub(:query, @vector) { assert_equal [ @child ], search("related") }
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
        EmbeddingGemma.stub(:query, nil) do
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
        embed(SearchEntry.where(comment_id: row.id))
        @child.update!(progress: 0.5)
        row.touch
        @root.update!(description: "renamedancestor")
        SourceIndexer.creative(@root.id)
        assert_nil SearchEntry.find_by(creative_id: @child.id).source_updated_at

        EmbeddingGemma.stub(:query, nil) do
          assert_equal [ @child ], search("childtitle")
          assert_equal [ @child ], screen("childtitle")
          assert_equal [ @child ], screen("needle")
        end
        EmbeddingGemma.stub(:query, @vector) { assert_equal [ @child ], search("related") }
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

        EmbeddingGemma.stub(:query, nil) do
          assert_not_includes retrieve, parent.id
          assert_equal [ parent.id ], retrieve(tags: "picked")
          assert_equal [ parent.id ], retrieve(progress_min: 0.5)
          assert_equal [ parent.id ], retrieve(progress_min: 0.5, progress_max: 0.9)
          assert_equal [ parent.id ], retrieve(updated_since: 1.day.ago.iso8601)
          assert_empty retrieve(tags: "missing")
        end

        SearchEntry.where(creative_id: [ *fillers, parent ]).update_all(body: "unrelated")
        embed(SearchEntry.where(creative_id: [ *fillers, parent ]))
        EmbeddingGemma.stub(:query, @vector) do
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

      test "backfill converts cached vectors without embedding them again" do
        prepare_index
        entries = SearchEntry.where(creative_id: @child.id)
        embed(entries)
        db = SearchEntry.connection
        db.execute("ALTER TABLE collavre_search.gemma ALTER COLUMN embedding TYPE vector(768) USING embedding::vector(768)")
        assert_equal "vector(768)", embedding_type

        EmbeddingGemma.stub(:embed, ->(*) { flunk "already embedded" }) { EmbeddingBackfill.run(entries) }

        assert_equal "halfvec(768)", embedding_type
        EmbeddingGemma.stub(:query, @vector) { assert_equal [ @child ], search("related") }
      end

      private

      def embedding_type
        SearchEntry.connection.select_value(<<~SQL)
          SELECT format_type(atttypid, atttypmod) FROM pg_attribute
          WHERE attrelid = 'collavre_search.gemma'::regclass AND attname = 'embedding'
        SQL
      end

      def prepare_index(enable: true)
        db = SearchEntry.connection
        skip unless db.adapter_name == "PostgreSQL" && db.select_value("SELECT EXISTS (SELECT FROM pg_extension WHERE extname = 'vector')")

        @root = Creative.create!(user: @user, description: "ancestorname")
        @child = Creative.create!(user: @user, parent: @root, description: "childtitle")
        [ @root, @child ].each { |row| SourceIndexer.creative(row.id) }
        EmbeddingBackfill.run(SearchEntry.none) if enable
      end

      def embed(entries)
        EmbeddingGemma.stub(:embed, ->(texts) { texts.map { @vector } }) { EmbeddingBackfill.run(entries) }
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
