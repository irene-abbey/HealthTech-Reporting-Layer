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

-- cost of check 2: what those bills are worth
-- what it measures: the charges on bills whose encounter doesn't exist, and
--   their share of all charges; revenue by specialty (question 4) falls short
--   by this amount unless they are kept under Unknown specialty
-- result: 311 bills, 636,177.56 charged: 0.24% of all charges
SELECT count(*) AS bills, sum(b.charge_amount) AS orphan_charges,
       round(100.0 * sum(b.charge_amount) / (SELECT sum(charge_amount) FROM billing), 2) AS pct_of_all_charges
FROM billing AS b
LEFT JOIN encounters AS e ON e.encounter_id = b.encounter_id
WHERE b.encounter_id IS NOT NULL AND e.encounter_id IS NULL;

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

-- check 3, continued: when department starts being recorded
-- what it measures: the first admission date with a department_id, the
--   nearest the data gets to the date of the system upgrade; before it,
--   department at the time of the visit was never recorded
-- result: 2025-07-01: department is empty for every encounter admitted before then,
--   the first 10 of the extract's 24 months
SELECT min(admission_date) AS first_department_recorded
FROM encounters WHERE department_id IS NOT NULL;

-- check 4a: encounters with no specialty of their own
-- table and column: encounters.specialty_id
-- what could go wrong: the encounter can't be placed by specialty in
--   questions 1, 3 and 4 if a report uses this column; the inner join in
--   question 1 drops it altogether
-- result: 0 encounters: specialty_id is always filled in, so nothing is dropped
--   for want of a specialty (no problem found)
SELECT count(*) AS encounters_with_no_specialty
FROM encounters
WHERE specialty_id IS NULL;

-- check 4b: encounters whose specialty is filled in but differs from their provider's
-- table and column: encounters.specialty_id against providers.specialty_id
-- what could go wrong: the same encounter is counted under a different
--   specialty depending on which column a report uses
-- result: 1,397 encounters (1.01% of 138,688): every disagreement is a different
--   specialty, none an empty one
SELECT count(*) AS specialty_copy_differs
FROM encounters AS e
JOIN providers AS p ON p.provider_id = e.provider_id
WHERE e.specialty_id IS NOT NULL
  AND e.specialty_id <> p.specialty_id;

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

-- cost of check 6: the extra primary diagnoses
-- what it measures: how many primary diagnoses there are beyond one per
--   encounter; a report of primary diagnosis and procedure pairs would count
--   each encounter that many extra times. Question 2 as written counts every
--   diagnosis, so it is not inflated by these
-- result: 1,517 primary diagnoses beyond one per encounter
SELECT sum(n - 1) AS extra_primary_rows
FROM (SELECT count(*) AS n FROM diagnoses WHERE is_primary
      GROUP BY encounter_id HAVING count(*) > 1) AS x;

-- check 7: visit_type spellings
-- table and column: encounters.visit_type
-- what could go wrong: a second spelling would split question 1's counts by
--   visit type
-- result: only outpatient, emergency and inpatient occur: no problem found
SELECT visit_type, count(*)
FROM encounters
GROUP BY visit_type
ORDER BY count(*) DESC;

-- check 8: ICD-10 codes written more than one way
-- table and column: diagnoses.icd10_code
-- what could go wrong: codes are entered by hand in more than one system, so
--   one diagnosis can appear as, say, E11.9 and e119; question 2 would split
--   that diagnosis into two pairs and undercount both. Normalised here by
--   trimming spaces, removing the dot and upper-casing
-- result: 17 codes are written two ways, each with and without its dot (E11.9 and
--   E119); 15,114 diagnosis rows (5.91% of 255,612) use the form without the
--   dot. Question 2 finds 555 pairs as written but 300 once the two spellings
--   are merged, and 5 of its top 10 pairs change (cost of check 8 below)
SELECT upper(replace(trim(icd10_code), '.', '')) AS normalised_code,
       count(DISTINCT icd10_code) AS spellings,
       string_agg(DISTINCT icd10_code, ', ') AS as_written
FROM diagnoses
GROUP BY 1
HAVING count(DISTINCT icd10_code) > 1
ORDER BY spellings DESC;

-- cost of check 8: what the two spellings do to question 2
-- what it measures: the number of diagnosis and procedure pairs as written,
--   and after the two spellings of each code are merged
-- result: 555 pairs as written, 300 merged; the most common pair rises from
--   1,568 to 1,619 encounters, and 5 of the top 10 pairs change
SELECT (SELECT count(*)
        FROM (SELECT DISTINCT d.icd10_code, p.cpt_code
              FROM diagnoses AS d
              JOIN procedures AS p ON p.encounter_id = d.encounter_id) AS a) AS pairs_as_written,
       (SELECT count(*)
        FROM (SELECT DISTINCT upper(replace(trim(d.icd10_code), '.', '')), p.cpt_code
              FROM diagnoses AS d
              JOIN procedures AS p ON p.encounter_id = d.encounter_id) AS b) AS pairs_merged;
