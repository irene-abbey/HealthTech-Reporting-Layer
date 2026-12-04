-- run_all.sql
-- Builds the reporting layer from nothing and fills it, in one command:
--   psql -d healthtech -f sql/reporting/run_all.sql
-- Needs the clinical schema loaded (M04_Resources/schema.sql and load.sql).
-- Safe to run again: it creates only what is missing, then refreshes.
-- Everything it runs, in order (refresh.sql pulls in the rest):
--   01_schema.sql, 05_summaries.sql, 08_data_quality.sql, then refresh.sql:
--     02_load_dimensions.sql, 03_provider_history.sql, 04_load_facts.sql,
--     the four view refreshes, 09_record_data_quality.sql
-- Not run here: 06_layer_questions.sql and 07_time_layer.sql (timings, Part 4),
--   and tests.sql (run it after this file).

\set ON_ERROR_STOP on

\echo 1/4 tables
\ir 01_schema.sql
\echo 2/4 summaries
\ir 05_summaries.sql
\echo 3/4 data-quality watch
\ir 08_data_quality.sql
\echo 4/4 refresh
\ir refresh.sql
