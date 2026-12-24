# Search Index

`search_entries` holds the search text of every creative and comment in one
table. Flat text searches and creative retrieval can use it together with a
local EmbeddingGemma model.

## Enable hybrid search

On PostgreSQL, finish the text backfill, install the vector extension, and
provide embeddinggemma through Ollama on loopback port 11434. Run
`bin/rails collavre:embed_search` to create the optional
`collavre_search.gemma` cache and fill it. Rerun after edits to refresh
missing or changed vectors. The cache is rebuildable and outside schema.rb.
The table's presence enables hybrid search even during a partial backfill.
SQLite, installations without this table, tree mode and combined UI filters
retain the existing search.

Both candidate lists apply live access and comment visibility. Keywords
must all match one source, possibly across chunks. Stale entries stay
searchable, so an edited source can match its old text until its job runs.
Retrieval filters apply to the matches before the result limit. Merge creative IDs with reciprocal rank fusion (k=60), giving
the first matching creative priority for short queries. Return at most 50
creatives, with up to 20 semantic candidates above a provisional cosine
similarity floor of 0.4. A failed local query embedding leaves keyword
search available.

## What an entry holds

Each row is one chunk of one source: `creative_id` or `comment_id`, never both.

| Column | Meaning |
|--------|---------|
| `body` | Text without markup, in chunks of 1,400 characters that start every 1,300 |
| `context` | Two nearest ancestor titles for a creative; creative title and topic name for a comment |
| `digest` | SHA-256 of `context` and `body`; changes only when an embedding must be rebuilt |
| `source_updated_at` | The source's `updated_at` when it was read; null marks the entry stale |

Linked shells have no entries because their text belongs to the origin. A
streaming reply is indexed when its final text is saved. Waiting notices and
sources without text keep an empty chunk, which marks them as indexed.

## Rules for readers

- **Entries carry no permissions.** Join the live creative or comment and apply
  `PermissionResolver#visible`, `Comment.visible_to` and the tree scope before
  picking candidates. A copy of the private flag here could go stale and leak.
- **Never match `context` by keyword and never display it.** It can name
  ancestors the reader cannot see. It is input for embeddings only.
- Match several words across all chunks of a source, not within one chunk.

## Staying in step

- Saving text, or moving a source, queues `SearchIndexJob` for that source.
- Renaming a creative or topic marks the entries that use the name as stale. The
  next sweep refreshes them, so a title that autosaves repeatedly does not
  rebuild a long chat history each time.
- `SearchIndexSweepJob` runs hourly and indexes missing or stale sources, newest
  first. The first run is the backfill; creatives go before comments because
  a creative's first indexing marks its comments stale. To start it right after a deploy, run
  `Collavre::SearchIndexSweepJob.perform_later` in a console.
- Foreign keys delete entries with their source, even for `delete_all`.

A write that skips callbacks and leaves `updated_at` unchanged is not detected.
