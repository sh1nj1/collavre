# Search Index

`search_entries` holds the search text of every creative and comment in one
table. Flat text searches on screen and creative retrieval by agents read it
through `Collavre::Search::Hybrid`.

## When search reads the index

Search uses the index on PostgreSQL once every creative and comment has been
indexed. The sweep checks this when it ends and stores the `search_index_ready`
system setting. While a source keeps failing, the previous search stays and the
sweep logs `Search index not ready`.

Set it to `false` in a console to return to the previous search. Sweeps do not
change it back:

```ruby
Collavre::SystemSetting.find_or_initialize_by(key: "search_index_ready").update!(value: "false")
```

SQLite, tree mode and searches combined with other screen filters keep the
previous search.

## How results are ranked

- **Keywords:** all words must match one source, possibly across its chunks.
- **Meaning (optional):** an engine registered with
  `Collavre::Search::SemanticProvider` ranks the same sources. The
  [embedding engine](../../engines/collavre_embedding/README.md) is the one
  provided. Without it, or when it fails, keyword search still works.
- The two lists merge by reciprocal rank fusion (k=60). For queries of up to three
  words, the first matching creative comes first. At most 50 creatives return, with
  up to 20 candidates by meaning.

Core applies live access, comment visibility and tree scope before either list,
and hands a provider only those rows. Retrieval filters apply before the result
limit. Stale entries stay searchable, so an edited source can match its old text
until its job runs.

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
