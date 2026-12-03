-- 05_summaries.sql
-- The four questions, pre-computed as materialized views: each stores its
--   answer, so a question asked mid-meeting reads a few hundred rows instead
--   of working through the encounters. refresh.sql recomputes them after
--   every load. Reasoning: docs/decisions/ADR-003.
-- Created empty (WITH NO DATA) and filled by the refresh. Safe to run again.

SET search_path TO reporting;

-- Question 1: encounters and distinct patients by specialty, month and visit
--   type. Stored at month level because distinct patients can't be added up:
--   a patient seen in March and April is one patient in each month, but one,
--   not two, across both. A quarter needs its own count from fact_encounter.
CREATE MATERIALIZED VIEW IF NOT EXISTS q1_monthly_volume AS
SELECT s.specialty_name,
       d.month_start AS month,
       f.visit_type,
       count(*) AS encounters,
       count(DISTINCT f.patient_key) FILTER (WHERE f.patient_key <> 0) AS distinct_patients
FROM fact_encounter AS f
JOIN dim_specialty AS s ON s.specialty_key = f.specialty_key
JOIN dim_date AS d ON d.date_key = f.admission_date_key
GROUP BY s.specialty_name, d.month_start, f.visit_type
WITH NO DATA;

-- Question 2: how many encounters have each diagnosis together with each
--   procedure, with codes written one way (check 8).
CREATE MATERIALIZED VIEW IF NOT EXISTS q2_diagnosis_procedure_pairs AS
SELECT dx.icd10_code,
       dx.icd10_description,
       px.cpt_code,
       px.cpt_description,
       count(*) AS encounters_with_both
FROM bridge_encounter_diagnosis AS bd
JOIN bridge_encounter_procedure AS bp ON bp.encounter_id = bd.encounter_id
JOIN dim_diagnosis AS dx ON dx.diagnosis_key = bd.diagnosis_key
JOIN dim_procedure AS px ON px.procedure_key = bp.procedure_key
GROUP BY dx.icd10_code, dx.icd10_description, px.cpt_code, px.cpt_description
WITH NO DATA;

-- Question 3: readmission rate by specialty, under both definitions.
--   all_* : the brief's definition (any discharge, any new encounter)
--   inpatient_* : inpatient discharge followed by an inpatient admission
CREATE MATERIALIZED VIEW IF NOT EXISTS q3_readmission_by_specialty AS
SELECT s.specialty_name,
       count(*) FILTER (WHERE f.is_discharged) AS discharges,
       count(*) FILTER (WHERE f.readmitted_30d) AS readmissions,
       round(100.0 * count(*) FILTER (WHERE f.readmitted_30d)
             / nullif(count(*) FILTER (WHERE f.is_discharged), 0), 2) AS readmission_rate_pct,
       count(*) FILTER (WHERE f.readmitted_30d_inpatient IS NOT NULL) AS inpatient_discharges,
       count(*) FILTER (WHERE f.readmitted_30d_inpatient) AS inpatient_readmissions,
       round(100.0 * count(*) FILTER (WHERE f.readmitted_30d_inpatient)
             / nullif(count(*) FILTER (WHERE f.readmitted_30d_inpatient IS NOT NULL), 0), 2)
           AS inpatient_readmission_rate_pct
FROM fact_encounter AS f
JOIN dim_specialty AS s ON s.specialty_key = f.specialty_key
GROUP BY s.specialty_name
WITH NO DATA;

-- Question 4: revenue by specialty and month of billing, charged and paid
--   (which one counts as revenue is Dr Mensah's call, so both are shown).
--   Bills with no encounter appear under Unknown, so the total is whole.
CREATE MATERIALIZED VIEW IF NOT EXISTS q4_monthly_revenue AS
SELECT s.specialty_name,
       d.month_start AS month,
       count(*) AS bills,
       sum(b.charge_amount) AS charged,
       sum(b.paid_amount) AS paid
FROM fact_billing AS b
JOIN dim_specialty AS s ON s.specialty_key = b.specialty_key
JOIN dim_date AS d ON d.date_key = b.billed_date_key
GROUP BY s.specialty_name, d.month_start
WITH NO DATA;
