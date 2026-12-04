-- tests.sql
-- Checks the reporting layer after a refresh. Each test prints one row:
--   its name, the result, and pass or FAIL. Every line should say pass.
-- Run: psql -d healthtech -f sql/reporting/tests.sql
-- Part R runs the refresh a second time, so run this after run_all.sql.

\set ON_ERROR_STOP on
SET search_path TO reporting;
\pset footer off

\echo
\echo Part A: nothing lost between the clinical tables and the layer

-- A1. Every encounter is in fact_encounter, once.
SELECT 'A1 encounters' AS test,
       (SELECT count(*) FROM fact_encounter) AS layer,
       (SELECT count(*) FROM clinical.encounters) AS clinical,
       CASE WHEN (SELECT count(*) FROM fact_encounter) = (SELECT count(*) FROM clinical.encounters)
            THEN 'pass' ELSE 'FAIL' END AS result;

-- A2. Every bill is in fact_billing, including the 311 with no encounter.
SELECT 'A2 bills' AS test,
       (SELECT count(*) FROM fact_billing) AS layer,
       (SELECT count(*) FROM clinical.billing) AS clinical,
       CASE WHEN (SELECT count(*) FROM fact_billing) = (SELECT count(*) FROM clinical.billing)
            THEN 'pass' ELSE 'FAIL' END AS result;

-- A3. Total charges match to the cent.
SELECT 'A3 total charged' AS test,
       (SELECT sum(charge_amount) FROM fact_billing) AS layer,
       (SELECT sum(charge_amount) FROM clinical.billing) AS clinical,
       CASE WHEN (SELECT sum(charge_amount) FROM fact_billing) = (SELECT sum(charge_amount) FROM clinical.billing)
            THEN 'pass' ELSE 'FAIL' END AS result;

-- A4. Question 1's summary adds up to every encounter: no join dropped any.
SELECT 'A4 q1 adds up' AS test,
       (SELECT sum(encounters) FROM q1_monthly_volume) AS layer,
       (SELECT count(*) FROM clinical.encounters) AS clinical,
       CASE WHEN (SELECT sum(encounters) FROM q1_monthly_volume) = (SELECT count(*) FROM clinical.encounters)
            THEN 'pass' ELSE 'FAIL' END AS result;

-- A5. Question 4's summary adds up to total charges, Unknown included.
SELECT 'A5 q4 adds up' AS test,
       (SELECT sum(charged) FROM q4_monthly_revenue) AS layer,
       (SELECT sum(charge_amount) FROM clinical.billing) AS clinical,
       CASE WHEN (SELECT sum(charged) FROM q4_monthly_revenue) = (SELECT sum(charge_amount) FROM clinical.billing)
            THEN 'pass' ELSE 'FAIL' END AS result;

-- A6. Every encounter that has diagnoses or procedures in the clinical tables
--     has them in the bridges: checked encounter by encounter, not by totals.
SELECT 'A6 bridges complete' AS test,
       (SELECT count(*) FROM (SELECT DISTINCT encounter_id FROM clinical.diagnoses
                              EXCEPT SELECT encounter_id FROM bridge_encounter_diagnosis) AS missing_diagnoses)
     + (SELECT count(*) FROM (SELECT DISTINCT encounter_id FROM clinical.procedures
                              EXCEPT SELECT encounter_id FROM bridge_encounter_procedure) AS missing_procedures)
           AS layer,
       0 AS clinical,
       CASE WHEN (SELECT count(*) FROM (SELECT DISTINCT encounter_id FROM clinical.diagnoses
                                        EXCEPT SELECT encounter_id FROM bridge_encounter_diagnosis) AS missing_diagnoses)
               + (SELECT count(*) FROM (SELECT DISTINCT encounter_id FROM clinical.procedures
                                        EXCEPT SELECT encounter_id FROM bridge_encounter_procedure) AS missing_procedures) = 0
            THEN 'pass' ELSE 'FAIL' END AS result;

\echo
\echo Part B: the answers agree with the clinical tables

-- B1. Question 2 has exactly the pairs, and the counts, the clinical tables
--     give once the two spellings of each code are merged (check 8): no pair
--     dropped, added or counted differently.
WITH clinical_pairs AS (
    SELECT upper(replace(replace(d.icd10_code, '.', ''), ' ', '')) AS code_matched,
           trim(p.cpt_code) AS cpt_code,
           count(DISTINCT d.encounter_id) AS encounters_with_both
    FROM clinical.diagnoses AS d
    JOIN clinical.procedures AS p ON p.encounter_id = d.encounter_id
    GROUP BY 1, 2
),
layer_pairs AS (
    SELECT dx.code_matched, q.cpt_code, q.encounters_with_both
    FROM q2_diagnosis_procedure_pairs AS q
    JOIN dim_diagnosis AS dx ON dx.icd10_code = q.icd10_code
),
differences AS (
    (SELECT * FROM clinical_pairs EXCEPT SELECT * FROM layer_pairs)
    UNION ALL
    (SELECT * FROM layer_pairs EXCEPT SELECT * FROM clinical_pairs)
)
SELECT 'B1 q2 pairs match' AS test,
       (SELECT count(*) FROM layer_pairs) AS layer,
       (SELECT count(*) FROM clinical_pairs) AS clinical,
       CASE WHEN NOT EXISTS (SELECT 1 FROM differences) THEN 'pass' ELSE 'FAIL' END AS result;

-- B2. Question 3: discharges per specialty match the clinical count of
--     closed encounters.
SELECT 'B2 q3 discharges' AS test,
       (SELECT sum(discharges) FROM q3_readmission_by_specialty) AS layer,
       (SELECT count(*) FROM clinical.encounters WHERE discharge_date IS NOT NULL) AS clinical,
       CASE WHEN (SELECT sum(discharges) FROM q3_readmission_by_specialty)
               = (SELECT count(*) FROM clinical.encounters WHERE discharge_date IS NOT NULL)
            THEN 'pass' ELSE 'FAIL' END AS result;

-- B3. No encounter counts as its own readmission (the 180 discharged before
--     they were admitted).
SELECT 'B3 no self-readmission' AS test,
       count(*) AS layer, 0 AS clinical,
       CASE WHEN count(*) = 0 THEN 'pass' ELSE 'FAIL' END AS result
FROM fact_encounter AS f
WHERE f.readmitted_30d
  AND NOT EXISTS (SELECT 1 FROM clinical.encounters AS e
                  JOIN clinical.encounters AS r
                    ON r.patient_id = e.patient_id AND r.encounter_id <> e.encounter_id
                   AND r.admission_date > e.discharge_date AND r.admission_date <= e.discharge_date + 30
                  WHERE e.encounter_id = f.encounter_id);

\echo
\echo Part C: provider history (Type 2)

-- C1. Every provider has exactly one current row.
SELECT 'C1 one current row each' AS test,
       (SELECT count(*) FROM dim_provider WHERE is_current) AS layer,
       (SELECT count(*) FROM clinical.providers) AS clinical,
       CASE WHEN (SELECT count(*) FROM dim_provider WHERE is_current) = (SELECT count(*) FROM clinical.providers)
            THEN 'pass' ELSE 'FAIL' END AS result;

-- C2. Each provider's periods follow on with no gap and no overlap.
SELECT 'C2 periods follow on' AS test,
       count(*) AS layer, 0 AS clinical,
       CASE WHEN count(*) = 0 THEN 'pass' ELSE 'FAIL' END AS result
FROM (SELECT valid_to,
             lead(valid_from) OVER (PARTITION BY provider_id ORDER BY valid_from) AS next_from
      FROM dim_provider WHERE provider_id IS NOT NULL) AS p
WHERE next_from IS NOT NULL AND next_from <> valid_to;

-- C3. Each current row has the department clinical.providers holds today.
SELECT 'C3 current = clinical' AS test,
       count(*) AS layer, 0 AS clinical,
       CASE WHEN count(*) = 0 THEN 'pass' ELSE 'FAIL' END AS result
FROM dim_provider AS dp
JOIN clinical.providers AS p ON p.provider_id = dp.provider_id
WHERE dp.is_current AND dp.department_key IS DISTINCT FROM p.department_id;

-- C4. Each encounter points at the provider version valid on its admission
--     date (or the provider's first version, for a visit before their hire
--     date, or Unknown when the provider doesn't exist).
SELECT 'C4 version at the visit' AS test,
       count(*) AS layer, 0 AS clinical,
       CASE WHEN count(*) = 0 THEN 'pass' ELSE 'FAIL' END AS result
FROM fact_encounter AS f
JOIN dim_provider AS v ON v.provider_key = f.provider_key
WHERE f.provider_key <> 0
  AND NOT (f.admission_date >= v.valid_from AND f.admission_date < v.valid_to)
  AND f.admission_date >= (SELECT min(valid_from) FROM dim_provider AS w WHERE w.provider_id = v.provider_id);

\echo
\echo Part D: the data-quality watch

-- D1. The latest refresh recorded a result for every check.
SELECT 'D1 every check recorded' AS test,
       (SELECT count(*) FROM data_quality_result WHERE refresh_id = (SELECT max(refresh_id) FROM refresh_log)) AS layer,
       (SELECT count(*) FROM data_quality_check) AS clinical,
       CASE WHEN (SELECT count(*) FROM data_quality_result WHERE refresh_id = (SELECT max(refresh_id) FROM refresh_log))
               = (SELECT count(*) FROM data_quality_check)
            THEN 'pass' ELSE 'FAIL' END AS result;

-- D2. Its figures agree with the diagnosis's own checks: bills with no
--     encounter (check 2) and encounters with a missing patient (check 1).
WITH watch AS (
    SELECT max(problem_rows) FILTER (WHERE check_code = 'DQ06') AS orphan_bills,
           max(problem_rows) FILTER (WHERE check_code = 'DQ04') AS missing_patients
    FROM data_quality_result
    WHERE refresh_id = (SELECT max(refresh_id) FROM refresh_log)
),
direct AS (
    SELECT (SELECT count(*) FROM clinical.billing AS b
             WHERE b.encounter_id IS NOT NULL
               AND NOT EXISTS (SELECT 1 FROM clinical.encounters AS e WHERE e.encounter_id = b.encounter_id))
               AS orphan_bills,
           (SELECT count(*) FROM clinical.encounters AS e
             WHERE NOT EXISTS (SELECT 1 FROM clinical.patients AS p WHERE p.patient_id = e.patient_id))
               AS missing_patients
)
SELECT 'D2 agrees with diagnosis' AS test,
       watch.orphan_bills || ' bills, ' || watch.missing_patients || ' patients' AS layer,
       direct.orphan_bills || ' bills, ' || direct.missing_patients || ' patients' AS clinical,
       CASE WHEN (watch.orphan_bills, watch.missing_patients) = (direct.orphan_bills, direct.missing_patients)
            THEN 'pass' ELSE 'FAIL' END AS result
FROM watch, direct;

\echo
\echo Part R: a second refresh on unchanged data changes nothing

\ir refresh.sql

SELECT 'R1 same counts twice' AS test,
       last.encounters || '/' || last.bills || '/' || last.encounter_diagnoses || '/' || last.encounter_procedures AS layer,
       prev.encounters || '/' || prev.bills || '/' || prev.encounter_diagnoses || '/' || prev.encounter_procedures AS clinical,
       CASE WHEN (last.encounters, last.bills, last.encounter_diagnoses, last.encounter_procedures, last.provider_rows)
               = (prev.encounters, prev.bills, prev.encounter_diagnoses, prev.encounter_procedures, prev.provider_rows)
             AND last.provider_rows_added = 0 AND last.provider_rows_closed = 0
            THEN 'pass' ELSE 'FAIL' END AS result
FROM (SELECT * FROM refresh_log ORDER BY refresh_id DESC LIMIT 1) AS last,
     (SELECT * FROM refresh_log ORDER BY refresh_id DESC OFFSET 1 LIMIT 1) AS prev;

-- R2. The data-quality watch reads the second refresh as unchanged.
SELECT 'R2 watch sees no change' AS test,
       count(*) FILTER (WHERE status NOT IN ('unchanged', 'clear')) AS layer,
       0 AS clinical,
       CASE WHEN count(*) FILTER (WHERE status NOT IN ('unchanged', 'clear')) = 0
            THEN 'pass' ELSE 'FAIL' END AS result
FROM data_quality_latest;
