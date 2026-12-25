# frozen_string_literal: true

module Collavre
  module Search
    # Explicit opt-in. Keep the rebuildable pgvector cache outside schema.rb.
    class EmbeddingBackfill
      def self.run(entries = SearchEntry.all)
        SearchEntry.with_connection do |db|
          raise ArgumentError unless db.adapter_name == "PostgreSQL"

          prepare_cache(db)
          pending = entries.where.not(body: "").where.not(source_updated_at: nil)
            .where("NOT EXISTS (SELECT 1 FROM collavre_search.gemma g WHERE g.entry_id = search_entries.id AND g.digest = search_entries.digest)")
          pending.find_in_batches(batch_size: 16) { |batch| store(db, batch) }
        end
      end

      def self.prepare_cache(db)
        db.execute("CREATE SCHEMA IF NOT EXISTS collavre_search")
        db.execute(<<~SQL)
          CREATE TABLE IF NOT EXISTS collavre_search.gemma (
            entry_id bigint PRIMARY KEY REFERENCES search_entries(id) ON DELETE CASCADE,
            digest text NOT NULL, embedding halfvec(768) NOT NULL
          )
        SQL
        # Upgrade the opt-in cache once, preserving entry IDs and digests.
        return unless db.select_value(<<~SQL)
          SELECT EXISTS (
            SELECT FROM pg_attribute WHERE attrelid = 'collavre_search.gemma'::regclass
              AND attname = 'embedding' AND atttypid = 'vector'::regtype
          )
        SQL

        db.execute(<<~SQL)
          ALTER TABLE collavre_search.gemma
            ALTER COLUMN embedding TYPE halfvec(768) USING embedding::halfvec(768)
        SQL
      end
      private_class_method :prepare_cache

      def self.store(db, batch)
        vectors = EmbeddingGemma.embed(batch.map { |e| "title: #{e.context.presence || 'none'} | text: #{e.body}" })
        batch.zip(vectors).each do |entry, vector|
          db.execute(SearchEntry.sanitize_sql_array([ <<~SQL, vector.to_json, entry.id, entry.digest ]))
            INSERT INTO collavre_search.gemma (entry_id, digest, embedding)
            SELECT id, digest, ?::halfvec(768) FROM search_entries WHERE id = ? AND digest = ?
            ON CONFLICT (entry_id) DO UPDATE SET digest = excluded.digest, embedding = excluded.embedding
          SQL
        end
      end
      private_class_method :store
    end
  end
end
