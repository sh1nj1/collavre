namespace :collavre do
  desc "Enable hybrid search and refresh local EmbeddingGemma vectors (PostgreSQL with pgvector)"
  task embed_search: :environment do
    Collavre::Search::EmbeddingBackfill.run
  end
end
