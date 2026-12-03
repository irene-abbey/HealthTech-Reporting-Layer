-- 04_load_facts.sql
-- Rebuilds the two fact tables and the two bridges from the clinical tables.
-- A full rebuild, not an append: about half a million encounters reload in
--   seconds, and a rebuild can't drift from the source the way an append can
--   when an old encounter is corrected (a discharge date filled in later, say).
-- Run by refresh.sql, after 02 and 03, inside its transaction: anyone reading
--   the layer meanwhile sees the previous version until the whole refresh
--   commits, never a half-loaded table.

SET search_path TO reporting;

TRUNCATE fact_billing, bridge_encounter_diagnosis, bridge_encounter_procedure, fact_encounter;


-- 1. Readmission flags, worked out once here instead of in every report.
-- readmitted_30d, the brief's definition: discharged, then a new encounter for
--   the same patient admitted after the discharge date and within 30 days.
-- readmitted_30d_inpatient: an inpatient discharge followed, within the same
--   30 days, by an inpatient admission; nearer to how readmission penalties
--   are usually counted (planned outpatient follow-ups don't count).
-- r.encounter_id <> e.encounter_id: an encounter can't be its own readmission.
--   It matters for the 180 encounters discharged before they were admitted,
--   which would otherwise match themselves.
-- How: the encounters are copied once into a temporary table, indexed by
--   patient and admission date, and each discharge is joined to the same
--   patient's later encounters. Asking the clinical table once per discharge
--   (as question 3a does) never finishes: it has no index on patient_id, and
--   adding one would mean touching the clinical database.
CREATE TEMPORARY TABLE encounter_dates ON COMMIT DROP AS
SELECT encounter_id, patient_id, visit_type, admission_date, discharge_date
FROM clinical.encounters
WHERE patient_id IS NOT NULL;

CREATE INDEX ON encounter_dates (patient_id, admission_date);
ANALYZE encounter_dates;

CREATE TEMPORARY TABLE readmission ON COMMIT DROP AS
SELECT e.encounter_id,
       bool_or(r.encounter_id IS NOT NULL) AS readmitted_30d,
       CASE WHEN e.visit_type = 'inpatient'
            THEN bool_or(r.visit_type = 'inpatient') IS TRUE
       END AS readmitted_30d_inpatient
FROM encounter_dates AS e
LEFT JOIN encounter_dates AS r
       ON r.patient_id = e.patient_id
      AND r.encounter_id <> e.encounter_id
      AND r.admission_date >  e.discharge_date
      AND r.admission_date <= e.discharge_date + 30
WHERE e.discharge_date IS NOT NULL
GROUP BY e.encounter_id, e.visit_type;


-- 2. One row per encounter.
-- provider: the version valid on the admission date; an encounter before the
--   provider's first row takes their first row; a provider_id that points at
--   no provider gets Unknown (0).
-- department: the one recorded on the encounter (from 1 July 2025); before
--   that, the provider's department at the time, from dim_provider.
-- specialty: the encounter's own; if empty, the provider's; else Unknown.
INSERT INTO fact_encounter (encounter_id, patient_key, provider_key, specialty_key, department_key,
                            admission_date_key, specialty_source, admission_date, discharge_date,
                            visit_type, is_discharged, readmitted_30d, readmitted_30d_inpatient)
SELECT e.encounter_id,
       coalesce(pt.patient_key, 0),
       coalesce(pv.provider_key, 0),
       coalesce(s.specialty_key, nullif(pv.specialty_key, 0), 0),
       coalesce(d.department_key, pv.department_key, 0),
       coalesce(dd.date_key, 0),
       CASE WHEN s.specialty_key IS NOT NULL THEN 'encounter'
            WHEN coalesce(pv.specialty_key, 0) <> 0 THEN 'provider'
            ELSE 'unknown' END,
       e.admission_date,
       e.discharge_date,
       e.visit_type,
       e.discharge_date IS NOT NULL,
       r.readmitted_30d,
       r.readmitted_30d_inpatient
FROM clinical.encounters AS e
LEFT JOIN dim_patient    AS pt ON pt.patient_id    = e.patient_id
LEFT JOIN dim_specialty  AS s  ON s.specialty_id   = e.specialty_id
LEFT JOIN dim_department AS d  ON d.department_id  = e.department_id
LEFT JOIN dim_date       AS dd ON dd.calendar_date = e.admission_date
LEFT JOIN readmission    AS r  ON r.encounter_id   = e.encounter_id
LEFT JOIN LATERAL (
    SELECT v.provider_key, v.specialty_key, v.department_key
    FROM dim_provider AS v
    WHERE v.provider_id = e.provider_id
    ORDER BY (e.admission_date >= v.valid_from AND e.admission_date < v.valid_to) DESC,
             v.valid_from
    LIMIT 1
) AS pv ON true;


-- 3. One row per bill. A bill whose encounter doesn't exist (check 2) keeps an
--    empty encounter_id and Unknown specialty, so total revenue stays whole.
INSERT INTO fact_billing (billing_id, encounter_id, specialty_key, billed_date_key, billed_at,
                          charge_amount, paid_amount, payer_type, payment_status)
SELECT b.billing_id,
       fe.encounter_id,
       coalesce(fe.specialty_key, 0),
       coalesce(dd.date_key, 0),
       b.billed_at,
       b.charge_amount,
       b.paid_amount,
       b.payer_type,
       b.payment_status
FROM clinical.billing AS b
LEFT JOIN fact_encounter AS fe ON fe.encounter_id  = b.encounter_id
LEFT JOIN dim_date       AS dd ON dd.calendar_date = b.billed_at;


-- 4. Bridges (ADR-002): one row per encounter and diagnosis, and per
--    encounter and procedure, so a code recorded twice on one encounter, or
--    under both spellings, counts once.
INSERT INTO bridge_encounter_diagnosis (encounter_id, diagnosis_key, is_primary, code_as_written)
SELECT dg.encounter_id,
       dx.diagnosis_key,
       coalesce(bool_or(dg.is_primary), false),
       string_agg(DISTINCT dg.icd10_code, ', ' ORDER BY dg.icd10_code)
FROM clinical.diagnoses AS dg
JOIN dim_diagnosis AS dx ON dx.code_matched = upper(replace(replace(dg.icd10_code, '.', ''), ' ', ''))
JOIN fact_encounter AS fe ON fe.encounter_id = dg.encounter_id
GROUP BY dg.encounter_id, dx.diagnosis_key;

INSERT INTO bridge_encounter_procedure (encounter_id, procedure_key)
SELECT DISTINCT pr.encounter_id, px.procedure_key
FROM clinical.procedures AS pr
JOIN dim_procedure AS px ON px.cpt_code = trim(pr.cpt_code)
JOIN fact_encounter AS fe ON fe.encounter_id = pr.encounter_id;

ANALYZE fact_encounter, fact_billing, bridge_encounter_diagnosis, bridge_encounter_procedure;
