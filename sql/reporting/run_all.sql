-- run_all.sql
-- Builds the reporting layer from nothing and fills it, in one command:
--   psql -d healthtech -f sql/reporting/run_all.sql
-- Needs the clinical schema loaded (M04_Resources/schema.sql and load.sql).
-- Safe to run again: it creates only what is missing, then refreshes.

\set ON_ERROR_STOP on

\echo 1/4 tables
\ir 01_schema.sql
\echo 2/4 summaries
\ir 05_summaries.sql
\echo 3/4 data-quality watch
\ir 08_data_quality.sql
\echo 4/4 refresh
\ir refresh.sql
