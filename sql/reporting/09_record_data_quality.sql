-- 09_record_data_quality.sql
-- Records tonight's data-quality results, one row per check, against the
--   refresh that just ran. Run by refresh.sql, after the refresh_log row is
--   written and before COMMIT. Takes seconds even at factor 12: most checks
--   count rows the refresh has just built.
-- What each check means: reporting.data_quality_check, and 08_data_quality.sql.

SET search_path TO reporting;

INSERT INTO data_quality_result (refresh_id, check_code, problem_rows, total_rows)
SELECT (SELECT max(refresh_id) FROM refresh_log), check_code, problem_rows, total_rows
FROM (
    -- DQ01: codes that match once case, spaces and the dot are ignored, but
    --   are written more than one way
    SELECT 'DQ01' AS check_code,
           (SELECT count(*)
            FROM (SELECT code_matched
                  FROM (SELECT upper(replace(replace(icd10_code, '.', ''), ' ', '')) AS code_matched
                        FROM (SELECT DISTINCT icd10_code FROM clinical.diagnoses) AS spellings) AS matched
                  WHERE code_matched IS NOT NULL
                  GROUP BY code_matched
                  HAVING count(*) > 1) AS codes_written_twice) AS problem_rows,
           (SELECT count(*) FROM dim_diagnosis) AS total_rows
    UNION ALL
    SELECT 'DQ02',
           (SELECT count(*) FROM clinical.encounters AS e
                            JOIN clinical.providers AS p ON p.provider_id = e.provider_id
                            WHERE e.specialty_id IS NOT NULL AND e.specialty_id <> p.specialty_id),
           (SELECT count(*) FROM fact_encounter)
    UNION ALL
    SELECT 'DQ03',
           (SELECT count(*) FROM fact_encounter WHERE specialty_source <> 'encounter'),
           (SELECT count(*) FROM fact_encounter)
    UNION ALL
    SELECT 'DQ04',
           (SELECT count(*) FROM fact_encounter AS f
                            JOIN dim_patient AS p ON p.patient_key = f.patient_key
                            WHERE NOT p.is_registered),
           (SELECT count(*) FROM fact_encounter)
    UNION ALL
    SELECT 'DQ05',
           (SELECT count(*) FROM fact_encounter WHERE provider_key = 0),
           (SELECT count(*) FROM fact_encounter)
    UNION ALL
    SELECT 'DQ06',
           (SELECT count(*) FROM fact_billing WHERE encounter_id IS NULL),
           (SELECT count(*) FROM fact_billing)
    UNION ALL
    SELECT 'DQ07',
           (SELECT count(*) FROM (SELECT encounter_id FROM clinical.diagnoses WHERE is_primary
                                  GROUP BY encounter_id HAVING count(*) > 1) AS encounters_with_two_primaries),
           (SELECT count(*) FROM fact_encounter)
    UNION ALL
    SELECT 'DQ08',
           (SELECT count(*) FROM fact_encounter WHERE discharge_date < admission_date),
           (SELECT count(*) FROM fact_encounter)
    UNION ALL
    SELECT 'DQ09',
           (SELECT count(*) FROM clinical.encounters
                            WHERE admission_date >= date '2025-07-01' AND department_id IS NULL),
           (SELECT count(*) FROM fact_encounter WHERE admission_date >= date '2025-07-01')
    UNION ALL
    -- DQ10 counts every patient in a group that shares a name and date of
    --   birth (both records of a pair), not only the extra ones: either
    --   record could be the wrong one
    SELECT 'DQ10',
           (SELECT coalesce(sum(patients_in_group), 0)
            FROM (SELECT count(*) AS patients_in_group FROM clinical.patients
                  GROUP BY lower(trim(first_name)), lower(trim(last_name)), date_of_birth
                  HAVING count(*) > 1) AS duplicate_groups),
           (SELECT count(*) FROM clinical.patients)
    UNION ALL
    SELECT 'DQ11',
           (SELECT count(*) FROM fact_encounter
                            WHERE visit_type IS NULL
                               OR visit_type NOT IN ('outpatient', 'inpatient', 'emergency')),
           (SELECT count(*) FROM fact_encounter)
) AS checks;
