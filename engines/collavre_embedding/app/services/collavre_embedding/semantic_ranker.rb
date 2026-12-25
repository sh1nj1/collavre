# frozen_string_literal: true

module CollavreEmbedding
  # Core's semantic provider. It ranks only the rows core hands it, which
  # already hold the reader's permissions. See Collavre::Search::SemanticProvider.
  class SemanticRanker
    MAX_DISTANCE = 0.6

    def rank(query, sources, limit:)
      return [] unless CollavreEmbedding.ollama_url && Backfill.started?

      vector = EmbeddingGemma.query(query).to_json
      scored = sources.flat_map { |rows| nearest(rows, vector, limit) }
      ids = scored.sort_by { |id, score| [ score, id ] }.map(&:first).uniq
      limit ? ids.first(limit) : ids
    end

    private

    # An entry whose text changed after it was embedded no longer shares a digest.
    def nearest(rows, vector, limit)
      distance = Arel.sql(Collavre::SearchEntry.sanitize_sql_array([ "MIN(g.embedding <=> ?::halfvec(768))", vector ]))
      rows.joins("JOIN collavre_search.gemma g ON g.entry_id = e.id AND g.digest = e.digest")
        .group("creatives.id").having("MIN(g.embedding <=> ?::halfvec(768)) <= ?", vector, MAX_DISTANCE)
        .order(distance, "creatives.id").limit(limit).pluck("creatives.id", distance)
    end
  end
end
