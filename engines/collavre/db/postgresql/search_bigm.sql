-- Run with psql in autocommit mode after a DBA enables pg_bigm.
-- Keep the expression in sync with Collavre::Search::Hybrid#matches.
\set ON_ERROR_STOP on
CREATE INDEX CONCURRENTLY index_search_entries_on_lower_body_bigm
  ON search_entries USING gin (lower(body) gin_bigm_ops);
ANALYZE search_entries;
