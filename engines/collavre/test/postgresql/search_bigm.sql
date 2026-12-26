-- Run in a disposable PostgreSQL database with pg_bigm enabled.
\set ON_ERROR_STOP on
CREATE SCHEMA search_bigm_test;
SET search_path = search_bigm_test, public;
CREATE TABLE search_entries (id integer PRIMARY KEY, body text NOT NULL);
INSERT INTO search_entries VALUES
  (1, '검색 ABC 100%'), (2, '검색 abc 1000'), (3, 'pg_upgrade'), (4, 'pgXupgrade');

CREATE VIEW matches AS
  SELECT id FROM search_entries
  WHERE lower(body) LIKE ANY (ARRAY['%검색%', '%pg\_upgrade%'])
    AND (lower(body) LIKE '%100\%%' OR lower(body) LIKE '%upgrade%');
CREATE TABLE baseline AS SELECT id FROM matches;
\ir ../../db/postgresql/search_bigm.sql
SET enable_seqscan = off;
DO $$
DECLARE
  plan json;
BEGIN
  EXECUTE 'EXPLAIN (FORMAT JSON) SELECT id FROM matches' INTO plan;
  IF plan::text NOT LIKE '%index_search_entries_on_lower_body_bigm%' THEN
    RAISE EXCEPTION 'Expected a bigram index scan: %', plan;
  END IF;
  IF ARRAY(SELECT id FROM matches ORDER BY id) <> ARRAY[1, 3]
     OR ARRAY(SELECT id FROM matches ORDER BY id) <> ARRAY(SELECT id FROM baseline ORDER BY id) THEN
    RAISE EXCEPTION 'Indexed results differ from literal LIKE matches';
  END IF;
END $$;
DROP SCHEMA search_bigm_test CASCADE;
