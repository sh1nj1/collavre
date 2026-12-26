# Search Index

`search_entries` holds the search text of creatives and written comments in one
table. Flat text searches on screen and creative retrieval by agents read it
through `Collavre::Search::Hybrid`.

## When search reads the index

Search uses the index on PostgreSQL once everything that belongs in it has been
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

A source without text keeps an empty chunk, which marks it as indexed.

## What is left out

`Collavre::Search::Sources` holds these rules for indexing and for the sweep.

- **Comments without an author:** inbox notices, GitHub events, waiting notices
  and other automatic text that repeats what is written elsewhere. A merged or
  compressed summary whose author's account was deleted stays.
- **Replies that are only a provider error**, starting with `⚠️ AI Error:`.
- **Linked shells**, because their text belongs to the origin.
- **Streaming replies**, until their final text is saved.

An engine decides for its own messages: create a comment with
`user: nil, skip_default_user: true` to keep it out of search, or with an author
to make it searchable. A comment that stops qualifying loses its entries.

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

## Optional PostgreSQL bigram index

For global keyword searches, `Search::Hybrid` matches escaped substrings against
`lower(body)`. A GIN expression index can accelerate this step, including
two-character Korean queries. Broad matches can still spend time checking
permissions, grouping sources and sorting. Subtree searches use a different
access path. No application flag or embedding provider is required.

This is a manual database operation. Deploying the app leaves PostgreSQL and
SQLite unchanged. Before enabling it, have the database administrator install
[pg_bigm](https://github.com/pgbigm/pg_bigm) for the server's PostgreSQL major
version, follow its preload instructions and run `CREATE EXTENSION pg_bigm;`
in the target database. Keep rechecks enabled for exact LIKE semantics.
Provision the same extension on restore targets before restoring a dump.

1. In a disposable database with the extension enabled, run
   `psql -X -d "$TEST_DATABASE_URL" -f engines/collavre/test/postgresql/search_bigm.sql`.
   The test forces an index plan and checks escaped wildcards and Korean text.
2. Check free disk space for the index, build files and WAL. As the table owner,
   during low traffic, run
   `psql -X -d "$DATABASE_URL" -f engines/collavre/db/postgresql/search_bigm.sql`.
   Use the application search path and autocommit. Concurrent builds allow
   writes but consume CPU and I/O and may wait for open transactions.
3. Verify validity and size with the query below. Check representative searches
   with `EXPLAIN (ANALYZE, BUFFERS)` in staging. The planner may still choose a
   sequential scan for frequent terms.

```sql
SELECT indisvalid, pg_size_pretty(pg_relation_size(indexrelid))
FROM pg_index
WHERE indexrelid = 'index_search_entries_on_lower_body_bigm'::regclass;
```

For rollback, or to remove an invalid index after an interrupted build, run
`DROP INDEX CONCURRENTLY IF EXISTS index_search_entries_on_lower_body_bigm;`
outside a transaction. The extension can remain installed. Re-run the build
after a schema reload that recreates the table.
