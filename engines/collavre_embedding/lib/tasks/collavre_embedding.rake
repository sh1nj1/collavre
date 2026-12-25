namespace :collavre_embedding do
  desc "Embed new and changed search entries (PostgreSQL with pgvector, EMBEDDING_OLLAMA_URL)"
  task backfill: :environment do
    CollavreEmbedding::Backfill.run
  end
end
