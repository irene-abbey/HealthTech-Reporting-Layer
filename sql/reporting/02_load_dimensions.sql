-- 02_load_dimensions.sql
-- Loads the dimensions that don't keep history: dates, specialties,
--   departments, patients, diagnoses and procedures.
-- Each is an upsert: new rows are added, changed ones are updated, and no row
--   is ever deleted, so the keys the facts point at stay valid. Running it twice
--   changes nothing the second time.
-- Run by refresh.sql, inside its transaction. Reads clinical; writes reporting.

SET search_path TO reporting;


-- Dates: every day from 2024 to 2027, which covers the extract (September 2024
--   to August 2026) and next year's growth. Key 0 is Unknown.
INSERT INTO dim_date (date_key, calendar_date, month_start, year, month)
SELECT to_char(d, 'YYYYMMDD')::integer,
       d::date,
       date_trunc('month', d)::date,
       extract(year FROM d)::integer,
       extract(month FROM d)::integer
FROM generate_series(date '2024-01-01', date '2027-12-31', interval '1 day') AS d
ON CONFLICT (date_key) DO NOTHING;

INSERT INTO dim_date (date_key, calendar_date, month_start, year, month)
VALUES (0, date '1900-01-01', date '1900-01-01', 1900, 1)
ON CONFLICT (date_key) DO NOTHING;


-- Specialties and departments: one row each, keyed by the clinical id, plus
--   Unknown.
INSERT INTO dim_specialty (specialty_key, specialty_id, specialty_name)
VALUES (0, NULL, 'Unknown')
ON CONFLICT (specialty_key) DO NOTHING;

INSERT INTO dim_specialty (specialty_key, specialty_id, specialty_name)
SELECT specialty_id, specialty_id, coalesce(specialty_name, 'Unnamed specialty ' || specialty_id)
FROM clinical.specialties
ON CONFLICT (specialty_key) DO UPDATE
    SET specialty_name = EXCLUDED.specialty_name;

INSERT INTO dim_department (department_key, department_id, department_name, hospital_name)
VALUES (0, NULL, 'Unknown', NULL)
ON CONFLICT (department_key) DO NOTHING;

INSERT INTO dim_department (department_key, department_id, department_name, hospital_name)
SELECT department_id, department_id,
       coalesce(department_name, 'Unnamed department ' || department_id),
       hospital_name
FROM clinical.departments
ON CONFLICT (department_key) DO UPDATE
    SET department_name = EXCLUDED.department_name,
        hospital_name   = EXCLUDED.hospital_name;


-- Patients: the register, plus every patient id an encounter points at that
--   the register doesn't hold (check 1: 95 encounters), marked unregistered.
-- Sex is written 10 ways across source systems (F, f, Female, 2, ...). It is
--   cleaned to F, M or U; 1 and 2 are read as male and female, the ISO 5218
--   codes. The original is kept in sex_as_written. No question uses sex.
INSERT INTO dim_patient (patient_key, patient_id, date_of_birth, sex, sex_as_written, region, is_registered)
VALUES (0, NULL, NULL, 'U', NULL, NULL, false)
ON CONFLICT (patient_key) DO NOTHING;

INSERT INTO dim_patient (patient_key, patient_id, date_of_birth, sex, sex_as_written, region, is_registered)
SELECT patient_id,
       patient_id,
       date_of_birth,
       CASE upper(trim(sex))
           WHEN 'F' THEN 'F' WHEN 'FEMALE' THEN 'F' WHEN '2' THEN 'F'
           WHEN 'M' THEN 'M' WHEN 'MALE'   THEN 'M' WHEN '1' THEN 'M'
           ELSE 'U'
       END,
       sex,
       region,
       true
FROM clinical.patients
ON CONFLICT (patient_key) DO UPDATE
    SET date_of_birth  = EXCLUDED.date_of_birth,
        sex            = EXCLUDED.sex,
        sex_as_written = EXCLUDED.sex_as_written,
        region         = EXCLUDED.region,
        is_registered  = true;

INSERT INTO dim_patient (patient_key, patient_id, date_of_birth, sex, sex_as_written, region, is_registered)
SELECT DISTINCT e.patient_id, e.patient_id, NULL::date, 'U', NULL, NULL, false
FROM clinical.encounters AS e
WHERE e.patient_id IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM clinical.patients AS p WHERE p.patient_id = e.patient_id)
ON CONFLICT (patient_key) DO NOTHING;


-- Diagnoses: one row per code once case, spaces and the dot are ignored, so
--   E11.9 and E119 become one diagnosis (check 8). The form shown is the one
--   with the dot where either spelling has one; every spelling of a code
--   carries the same description in this extract.
INSERT INTO dim_diagnosis (code_matched, icd10_code, icd10_description)
SELECT upper(replace(replace(icd10_code, '.', ''), ' ', '')),
       coalesce(max(upper(trim(icd10_code))) FILTER (WHERE icd10_code LIKE '%.%'),
                max(upper(trim(icd10_code)))),
       min(icd10_description)
FROM clinical.diagnoses
WHERE icd10_code IS NOT NULL
GROUP BY 1
ON CONFLICT (code_matched) DO UPDATE
    SET icd10_code        = EXCLUDED.icd10_code,
        icd10_description = EXCLUDED.icd10_description;


-- Procedures: one row per CPT code; each code carries one description.
INSERT INTO dim_procedure (cpt_code, cpt_description)
SELECT trim(cpt_code), min(cpt_description)
FROM clinical.procedures
WHERE cpt_code IS NOT NULL
GROUP BY 1
ON CONFLICT (cpt_code) DO UPDATE
    SET cpt_description = EXCLUDED.cpt_description;
