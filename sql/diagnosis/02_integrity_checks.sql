-- 02_integrity_checks.sql
-- Counts each data problem in the HealthTech clinical extract.
-- Run on the sample database (healthtech), straight after M04_Resources/load.sql.
-- Each check names the table and column, what could go wrong, and its result.

SET search_path TO clinical;

-- check 1: encounters whose patient_id points at no patient
-- table and column: encounters.patient_id against patients
-- what could go wrong: these encounters can't be tied to a person, so
--   question 1 can't count them as distinct patients, and question 3 can't
--   follow them to a readmission
-- result: 95 encounters

SELECT COUNT(*) AS "encounters_with_no_patient"
FROM encounters e
LEFT JOIN patients p ON e.patient_id = p.patient_id
WHERE p.patient_id IS NULL
    AND e.patient_id IS NOT NULL;

-- check 2: bills whose encounter_id points at no encounter
-- table and column: billing.encounter_id against encounters
-- what could go wrong: these bills have no encounter to take a specialty or
--   month from, so revenue by specialty in question 4 falls short of total
--   billed revenue by their amount
-- result: 311 bills

SELECT COUNT(*) AS "bills_with_no_encounter"
FROM billing b
LEFT JOIN encounters e ON b.encounter_id = e.encounter_id
WHERE e.encounter_id IS NULL
    AND b.encounter_id IS NOT NULL;

-- check 3: encounters with no department_id, and the total number of encounters
-- table and column: encounters.department_id
-- what could go wrong: department_id was added partway through the extract,
--   so any breakdown by department covers only part of the period, and
--   encounters can't show which department a provider was in before the change
-- result: 57,434 of 138,688 encounters (41%)

SELECT COUNT(*) FILTER (WHERE department_id IS NULL) AS "encounters_with_no_department_id",
       COUNT(*) AS "total_encounters"
FROM encounters;