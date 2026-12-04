-- refresh.sql
-- Refreshes the whole reporting layer from the clinical tables, in one
--   transaction: if any step fails, nothing changes, and readers keep seeing
--   the previous version until it commits.
-- Schedule: every night at 02:00, outside the hours the DBA protects (see
--   README, "Refresh schedule"). It reads the clinical tables only, and only
--   during this run. Safe to run any number of times: a second run on
--   unchanged data gives the same row counts (tests.sql, part R).
-- Run: psql -d healthtech -f sql/reporting/refresh.sql

\set ON_ERROR_STOP on
SET search_path TO reporting;

BEGIN;

CREATE TEMPORARY TABLE refresh_started ON COMMIT DROP AS SELECT clock_timestamp() AS started_at;
CREATE TEMPORARY TABLE provider_rows_before ON COMMIT DROP AS
SELECT coalesce(max(provider_key), 0) AS max_key,
       count(*) FILTER (WHERE is_current) AS current_rows
FROM reporting.dim_provider;

\ir 02_load_dimensions.sql
\ir 03_provider_history.sql
\ir 04_load_facts.sql

-- Not CONCURRENTLY: inside this transaction the facts are already locked
--   until COMMIT, so readers wait a moment at 02:00 either way and then see the
--   new figures, never half-built ones. A daytime refresh would want
--   CONCURRENTLY, which needs a unique index on each view (ADR-003).
REFRESH MATERIALIZED VIEW reporting.q1_monthly_volume;
REFRESH MATERIALIZED VIEW reporting.q2_diagnosis_procedure_pairs;
REFRESH MATERIALIZED VIEW reporting.q3_readmission_by_specialty;
REFRESH MATERIALIZED VIEW reporting.q4_monthly_revenue;

INSERT INTO reporting.refresh_log (started_at, finished_at, encounters, bills, encounter_diagnoses,
                                   encounter_procedures, provider_rows, provider_rows_added,
                                   provider_rows_closed)
SELECT (SELECT started_at FROM refresh_started),
       clock_timestamp(),
       (SELECT count(*) FROM reporting.fact_encounter),
       (SELECT count(*) FROM reporting.fact_billing),
       (SELECT count(*) FROM reporting.bridge_encounter_diagnosis),
       (SELECT count(*) FROM reporting.bridge_encounter_procedure),
       (SELECT count(*) FROM reporting.dim_provider),
       -- rows added: the back-fill on the first run, then one per change
       (SELECT count(*) FROM reporting.dim_provider
         WHERE provider_key > (SELECT max_key FROM provider_rows_before)),
       -- rows closed: current rows ended by a change tonight
       (SELECT count(*) FROM reporting.dim_provider
         WHERE provider_key <= (SELECT max_key FROM provider_rows_before)
           AND NOT is_current AND valid_to = current_date);

\ir 09_record_data_quality.sql

COMMIT;

SELECT * FROM reporting.refresh_log ORDER BY refresh_id DESC LIMIT 1;

-- Tonight's data quality against the night before (docs/improvement.md)
SELECT check_code, description, problem_rows, problem_pct, previous_problem_rows, status
FROM reporting.data_quality_latest;
