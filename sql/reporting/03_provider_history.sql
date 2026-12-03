-- 03_provider_history.sql
-- Keeps dim_provider: one row per provider per department period (Type 2), so
--   reports about the past show the department a provider was in at the time.
-- Two jobs, both safe to run on every refresh:
--   1. Back-fill, the first time only: rebuilds each provider's past
--      departments from the encounters (step 2). Does nothing once
--      dim_provider holds providers.
--   2. Track, every time: compares each provider's department in
--      clinical.providers with their current row, and when it differs, closes
--      that row and adds a new one (step 3). This is the history the clinical
--      system doesn't keep, recorded from now on.
-- Run by refresh.sql, after 02_load_dimensions.sql, inside its transaction.
-- Reasoning and how much history is recoverable: docs/decisions/ADR-004.

SET search_path TO reporting;


-- 1. The Unknown provider, for encounters whose provider_id points at no
--    provider (240 encounters on the sample).
INSERT INTO dim_provider (provider_key, provider_id, full_name, specialty_key, department_key,
                          valid_from, valid_to, is_current, history_source)
OVERRIDING SYSTEM VALUE
VALUES (0, NULL, 'Unknown', 0, 0, date '1900-01-01', date '9999-12-31', false, 'unknown')
ON CONFLICT (provider_key) DO NOTHING;


-- 2. Back-fill (first run only).
-- What the data allows (ADR-004):
--   from 1 July 2025, each encounter records its department, so a provider's
--   department can be read month by month: the department of most of their
--   encounters that month. Consecutive months in the same department become
--   one period, marked 'inferred from encounters'.
--   before 1 July 2025, nothing records it. The provider is assumed to have
--   been in the department of their first recorded month, back to their hire
--   date, marked 'assumed'. That is a guess, and the row says so.
WITH monthly AS (
    -- each provider's department per month: the one with most encounters;
    --   on a tie, the one seen latest in the month
    SELECT DISTINCT ON (e.provider_id, date_trunc('month', e.admission_date))
           e.provider_id,
           date_trunc('month', e.admission_date)::date AS month_start,
           e.department_id
    FROM clinical.encounters AS e
    JOIN clinical.providers AS p ON p.provider_id = e.provider_id
    WHERE e.department_id IS NOT NULL
    GROUP BY e.provider_id, date_trunc('month', e.admission_date), e.department_id
    ORDER BY e.provider_id, date_trunc('month', e.admission_date),
             count(*) DESC, max(e.admission_date) DESC, e.department_id
),
runs AS (
    -- months in a row with the same department share a run number
    SELECT provider_id, month_start, department_id,
           row_number() OVER (PARTITION BY provider_id ORDER BY month_start)
         - row_number() OVER (PARTITION BY provider_id, department_id ORDER BY month_start) AS run
    FROM monthly
),
periods AS (
    SELECT provider_id, department_id, min(month_start) AS first_month
    FROM runs
    GROUP BY provider_id, department_id, run
),
inferred AS (
    -- each period runs until the next one starts; the last stays open
    SELECT provider_id, department_id,
           first_month AS valid_from,
           coalesce(lead(first_month) OVER (PARTITION BY provider_id ORDER BY first_month),
                    date '9999-12-31') AS valid_to,
           row_number() OVER (PARTITION BY provider_id ORDER BY first_month) AS period_no
    FROM periods
),
backfill AS (
    -- the inferred periods; the first is moved back to the upgrade date, since
    --   the first recorded month is July 2025 for everyone who had encounters
    SELECT i.provider_id, i.department_id,
           CASE WHEN i.period_no = 1 THEN least(i.valid_from, date '2025-07-01') ELSE i.valid_from END AS valid_from,
           i.valid_to,
           'inferred from encounters' AS history_source
    FROM inferred AS i
    UNION ALL
    -- before the upgrade: assumed to be the first recorded department
    SELECT i.provider_id, i.department_id,
           coalesce(p.hired_at, date '1900-01-01'),
           date '2025-07-01',
           'assumed'
    FROM inferred AS i
    JOIN clinical.providers AS p ON p.provider_id = i.provider_id
    WHERE i.period_no = 1
      AND coalesce(p.hired_at, date '1900-01-01') < date '2025-07-01'
    UNION ALL
    -- providers with no recorded department at all: today's, assumed throughout
    SELECT p.provider_id, p.department_id,
           coalesce(p.hired_at, date '1900-01-01'),
           date '9999-12-31',
           'assumed'
    FROM clinical.providers AS p
    WHERE NOT EXISTS (SELECT 1 FROM inferred AS i WHERE i.provider_id = p.provider_id)
)
INSERT INTO dim_provider (provider_id, full_name, specialty_key, department_key,
                          valid_from, valid_to, is_current, history_source)
SELECT b.provider_id,
       p.full_name,
       coalesce(s.specialty_key, 0),
       coalesce(d.department_key, 0),
       b.valid_from,
       b.valid_to,
       b.valid_to = date '9999-12-31',
       b.history_source
FROM backfill AS b
JOIN clinical.providers AS p ON p.provider_id = b.provider_id
LEFT JOIN dim_specialty AS s ON s.specialty_id = p.specialty_id
LEFT JOIN dim_department AS d ON d.department_id = b.department_id
WHERE NOT EXISTS (SELECT 1 FROM dim_provider WHERE provider_id IS NOT NULL);


-- 3. Track changes (every run).
-- Names are corrected in place on every row (a typo fix isn't history).
UPDATE dim_provider AS dp
SET full_name = p.full_name
FROM clinical.providers AS p
WHERE p.provider_id = dp.provider_id
  AND dp.full_name IS DISTINCT FROM p.full_name;

-- A provider whose department or specialty differs from their current row:
--   close the current row today, and open a new one from today.
CREATE TEMPORARY TABLE provider_changes ON COMMIT DROP AS
SELECT dp.provider_key,
       p.provider_id,
       p.full_name,
       coalesce(s.specialty_key, 0)  AS specialty_key,
       coalesce(d.department_key, 0) AS department_key
FROM clinical.providers AS p
JOIN dim_provider AS dp ON dp.provider_id = p.provider_id AND dp.is_current
LEFT JOIN dim_specialty AS s ON s.specialty_id = p.specialty_id
LEFT JOIN dim_department AS d ON d.department_id = p.department_id
WHERE (dp.department_key, dp.specialty_key)
      IS DISTINCT FROM (coalesce(d.department_key, 0), coalesce(s.specialty_key, 0))
  AND dp.valid_from < current_date;

UPDATE dim_provider AS dp
SET valid_to = current_date,
    is_current = false
FROM provider_changes AS c
WHERE dp.provider_key = c.provider_key;

INSERT INTO dim_provider (provider_id, full_name, specialty_key, department_key,
                          valid_from, valid_to, is_current, history_source)
SELECT provider_id, full_name, specialty_key, department_key,
       current_date, date '9999-12-31', true, 'observed at refresh'
FROM provider_changes;

-- A provider new to the clinical system: one current row from their hire date.
INSERT INTO dim_provider (provider_id, full_name, specialty_key, department_key,
                          valid_from, valid_to, is_current, history_source)
SELECT p.provider_id, p.full_name,
       coalesce(s.specialty_key, 0), coalesce(d.department_key, 0),
       least(coalesce(p.hired_at, current_date), current_date), date '9999-12-31', true,
       'observed at refresh'
FROM clinical.providers AS p
LEFT JOIN dim_specialty AS s ON s.specialty_id = p.specialty_id
LEFT JOIN dim_department AS d ON d.department_id = p.department_id
WHERE NOT EXISTS (SELECT 1 FROM dim_provider AS dp WHERE dp.provider_id = p.provider_id);
