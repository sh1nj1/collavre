# Collavre Embedding

Optional engine that adds search by meaning to the core search, using
EmbeddingGemma on an Ollama server. Without it, or while it is not configured,
core searches by keyword only.

## Setup

1. Run PostgreSQL with pgvector 0.7 or later, and have a database administrator run
   `CREATE EXTENSION vector`.
2. Run Ollama with the model: `ollama pull embeddinggemma`.
3. Set **Admin → Integrations → Search by meaning** (`embedding_ollama_url`) or
   `EMBEDDING_OLLAMA_URL`, for example `http://127.0.0.1:11434`. Inside a container,
   127.0.0.1 is the container itself, so use an address that reaches the server.
4. When the [text index](../../docs/features/search-index.md) is ready, run
   `bin/rails collavre_embedding:backfill`.

The server receives the text of indexed creatives and comments, including private
ones, and every search query. Use one you control. Requests ignore HTTP proxy
settings.

## What is embedded

- Everything in the text index except comments shorter than 20 characters, such as
  "merge it". Those are found by keyword only.
- Entries with the same context and text are embedded once and share the vector.

## Keeping embeddings current

Run the backfill again to embed new and changed entries; it skips the rest. An
entry that changed since the last run is found by keyword only. Search can use
the vectors while a backfill is still running.

Clear the address to turn search by meaning off. The vectors stay and are used
again when it is set.

## How it fits

- `SemanticRanker` is registered with `Collavre::Search::SemanticProvider`. It ranks
  only the rows core hands it, which already hold the reader's permissions, comment
  visibility and tree scope. It must not query other sources.
- `Backfill` owns `collavre_search.gemma`, one `halfvec(768)` per search entry. The
  table is created by the backfill and is not in `schema.rb`, which SQLite also
  loads. It can be dropped and rebuilt.
- `EmbeddingGemma` holds everything specific to the model: prompts, vector size and
  request format. The model is not a setting because vectors from different models
  cannot be compared.
- Matches farther than a cosine distance of 0.6 are left out. That limit is
  provisional.
