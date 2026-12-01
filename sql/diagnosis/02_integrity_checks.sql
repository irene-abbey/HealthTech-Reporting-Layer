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

SELECT COUNT(*) FILTER (
                        WHERE department_id IS NULL) AS "encounters_with_no_department_id",
       COUNT(*) AS "total_encounters"
FROM encounters;


-- check 4: encounters whose specialty differs from their provider's specialty
-- table and column: encounters.specialty_id against providers.specialty_id
-- what could go wrong: the same encounter is counted under a different
--   specialty depending on which column a report uses, so questions 1, 3 and 4
--   disagree between reports. Includes encounters whose own specialty_id is
--   empty; leaves out encounters whose provider doesn't exist
-- result: 1,397 encounters (1.01%)
SELECT count(*) AS specialty_copy_disagrees
FROM encounters
JOIN providers ON encounters.provider_id = providers.provider_id
WHERE encounters.specialty_id IS DISTINCT
    FROM providers.specialty_id;

-- check 5: encounters with more than one bill
-- table and column: billing.encounter_id
-- what could go wrong: a join from encounters to billing repeats each of these
--   encounters once per bill, so encounter counts taken from that join are
--   inflated, and revenue in question 4 must add up bills, not count encounters
-- result: 421 encounters (0.30%)
SELECT count(*) AS encounters_with_more_than_one_bill
FROM
    (SELECT encounter_id
     FROM billing
     WHERE encounter_id IS NOT NULL
     GROUP BY encounter_id
     HAVING count(*) > 1) AS multiple_bills;

-- check 6: encounters with more than one primary diagnosis
-- table and column: diagnoses.encounter_id, diagnoses.is_primary
-- what could go wrong: each of these encounters is counted in more than one
--   diagnosis and procedure combination in question 2, so the combinations
--   add up to more than the encounters behind them
-- result: 1,515 encounters (1.09%)
SELECT count(*) AS encounters_with_more_than_one_primary_diagnosis
FROM
    (SELECT encounter_id
     FROM diagnoses
     WHERE is_primary
     GROUP BY encounter_id
     HAVING count(*) > 1) AS multiple_primary_diagnoses;