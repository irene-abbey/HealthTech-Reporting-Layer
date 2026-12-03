-- 06_layer_questions.sql
-- The four questions asked of the reporting layer, two ways:
--   a. from the pre-computed summaries: what a leadership meeting uses
--   b. from the star schema directly, with no summary: what any other
--      question would cost (a quarter instead of a month, say), and proof the
--      design holds even without the summaries
-- Each returns the same answer as the matching summary. Timed by
--   07_time_layer.sql; run on its own to see the answers.

SET search_path TO reporting;

-- question 1a: monthly volume, from the summary
SELECT specialty_name, month, visit_type, encounters, distinct_patients
FROM q1_monthly_volume
ORDER BY specialty_name, month, visit_type;

-- question 1b: the same, from fact_encounter
SELECT s.specialty_name, d.month_start AS month, f.visit_type,
       count(*) AS encounters,
       count(DISTINCT f.patient_key) FILTER (WHERE f.patient_key <> 0) AS distinct_patients
FROM fact_encounter AS f
JOIN dim_specialty AS s ON s.specialty_key = f.specialty_key
JOIN dim_date AS d ON d.date_key = f.admission_date_key
GROUP BY s.specialty_name, d.month_start, f.visit_type
ORDER BY s.specialty_name, d.month_start, f.visit_type;

-- question 2a: diagnosis and procedure pairs, from the summary
SELECT icd10_code, icd10_description, cpt_code, cpt_description, encounters_with_both
FROM q2_diagnosis_procedure_pairs
ORDER BY encounters_with_both DESC;

-- question 2b: the same, from the bridges
SELECT dx.icd10_code, dx.icd10_description, px.cpt_code, px.cpt_description,
       count(*) AS encounters_with_both
FROM bridge_encounter_diagnosis AS bd
JOIN bridge_encounter_procedure AS bp ON bp.encounter_id = bd.encounter_id
JOIN dim_diagnosis AS dx ON dx.diagnosis_key = bd.diagnosis_key
JOIN dim_procedure AS px ON px.procedure_key = bp.procedure_key
GROUP BY dx.icd10_code, dx.icd10_description, px.cpt_code, px.cpt_description
ORDER BY encounters_with_both DESC;

-- question 3a: readmission rate by specialty, from the summary
SELECT specialty_name, discharges, readmissions, readmission_rate_pct,
       inpatient_discharges, inpatient_readmissions, inpatient_readmission_rate_pct
FROM q3_readmission_by_specialty
ORDER BY readmission_rate_pct DESC;

-- question 3b: the same, from fact_encounter's pre-computed flags
SELECT s.specialty_name,
       count(*) FILTER (WHERE f.is_discharged) AS discharges,
       count(*) FILTER (WHERE f.readmitted_30d) AS readmissions,
       round(100.0 * count(*) FILTER (WHERE f.readmitted_30d)
             / nullif(count(*) FILTER (WHERE f.is_discharged), 0), 2) AS readmission_rate_pct
FROM fact_encounter AS f
JOIN dim_specialty AS s ON s.specialty_key = f.specialty_key
GROUP BY s.specialty_name
ORDER BY readmission_rate_pct DESC;

-- question 4a: monthly revenue by specialty, from the summary
SELECT specialty_name, month, bills, charged, paid
FROM q4_monthly_revenue
ORDER BY specialty_name, month;

-- question 4b: the same, from fact_billing
SELECT s.specialty_name, d.month_start AS month,
       count(*) AS bills, sum(b.charge_amount) AS charged, sum(b.paid_amount) AS paid
FROM fact_billing AS b
JOIN dim_specialty AS s ON s.specialty_key = b.specialty_key
JOIN dim_date AS d ON d.date_key = b.billed_date_key
GROUP BY s.specialty_name, d.month_start
ORDER BY s.specialty_name, d.month_start;
