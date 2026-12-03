-- 01_as_is_questions.sql
-- Answers Dr Mensah's four questions against the clinical schema as it is,
--   with no cleaning, so the known faults show in the results.
-- Run on healthtech for correctness; on healthtech_x4 and healthtech_x12 for timings.

SET search_path TO clinical;

-- question 1: how busy is each specialty, month by month?
-- what it does: counts encounters and distinct patients by specialty, month and
--   visit type, using encounters.specialty_id, the copy written by the front end
-- what it doesn't do: check that encounters.specialty_id matches the provider's
--   specialty (providers.specialty_id)
-- known faults:
--   1,397 encounters (1.01%) have a specialty different from their
--   provider's; they are counted under the front end's copy, so a report
--   using the provider's would disagree (check 4b); none has an empty
--   specialty, so the inner join drops nothing (check 4a)
--   95 encounters point at a patient who doesn't exist; they still count as
--   distinct patients, under ids that can't be traced to a person (check 1)
--   visit_type is free text, but only the three expected values occur
--   (check 7)

SELECT s.specialty_name,
       date_trunc('month', e.admission_date) AS month,
       e.visit_type,
       count(*) AS encounters,
       count(DISTINCT e.patient_id) AS distinct_patients
FROM encounters AS e
JOIN specialties AS s ON e.specialty_id = s.specialty_id
GROUP BY s.specialty_name,
         month,
         e.visit_type
ORDER BY s.specialty_name,
         month,
         e.visit_type;

-- question 2: which diagnoses and procedures occur together?
-- what it does: pairs every diagnosis of an encounter with every procedure of
--   the same encounter, and counts the distinct encounters for each pair of
--   diagnosis code and procedure code; descriptions are shown with min(), as
--   each code carries one description
-- what it doesn't do: separate primary diagnoses from secondary ones; every
--   diagnosis on the encounter is counted
-- known faults:
--   the join gives one row per diagnosis and procedure pair, so an encounter
--   with 2 diagnoses and 3 procedures becomes 6 rows; counting distinct
--   encounters, not rows, keeps each encounter once per pair
--   a diagnosis or procedure recorded twice in one encounter counts once
--   17 diagnosis codes are written two ways, with and without the dot
--   (E11.9 and E119), so their pairs are split: 555 pairs as written, 300
--   once merged, and 5 of the top 10 change (check 8)
--   1,515 encounters have more than one primary diagnosis (check 6); this query
--   counts all diagnoses, so it is not affected
--   diagnoses and procedures whose encounter is missing still pair with each
--   other if they share an encounter_id
-- result: 555 diagnosis and procedure pairs on the sample, as written; grouping
--   by code or by description gives the same 555

SELECT d.icd10_code,
       min(d.icd10_description) AS icd10_description,
       p.cpt_code,
       min(p.cpt_description) AS cpt_description,
       count(DISTINCT d.encounter_id) AS encounters_with_both
FROM diagnoses AS d
JOIN procedures AS p ON d.encounter_id = p.encounter_id
GROUP BY d.icd10_code,
         p.cpt_code
ORDER BY encounters_with_both DESC;

-- question 3: which specialties keep readmitting patients?
-- definition used: a readmission is a discharge followed by a new encounter for
--   the same patient, admitted after the discharge and within 30 days of it;
--   the rate is readmissions as a share of discharges, by the specialty of the
--   first encounter
-- what it doesn't do: tell a planned return (a scheduled follow-up) from an
--   unplanned one, or a transfer from a readmission
-- known faults (holes in the definition):
--   open encounters (no discharge_date) are left out of the base
--   dates have no time of day, so a readmission on the day of discharge is
--   missed (admission_date must be after discharge_date)
--   a readmission to a different specialty counts against the first specialty
--   a patient entered twice under two ids has their readmission missed
--   95 encounters point at a patient who doesn't exist (check 1)
--   the inner join to specialties drops encounters whose specialty_id is empty
--   any new encounter counts, including planned outpatient follow-ups, which
--   inflates every rate (about 24% on the sample)
-- question 3a: as an analyst would first write it, with a correlated subquery
-- the subquery runs once for every discharged encounter, and twice per row
-- the rate repeats the same subquery, as a first draft usually does
-- result: timed in every pass, cold and warm, at factor 4 and 12
--   (evidence/01_as_is_timings_x4.txt and _x12.txt); stopped at the 60-second
--   limit whenever it doesn't finish
-- skip_q3a: set only when the results are saved on the sample
--   (scripts/run_diagnosis.ps1), where 3b gives the same answer in seconds

\if :{?skip_q3a}
\else

SELECT s.specialty_name,
       count(*) AS discharges,
       count(*) FILTER (
                        WHERE EXISTS
                                (SELECT 1
                                 FROM encounters AS r
                                 WHERE r.patient_id = e.patient_id
                                     AND r.admission_date > e.discharge_date
                                     AND r.admission_date <= e.discharge_date + 30)) AS readmissions,
       round(count(*) FILTER (
                              WHERE EXISTS
                                      (SELECT 1
                                       FROM encounters AS r
                                       WHERE r.patient_id = e.patient_id
                                           AND r.admission_date > e.discharge_date
                                           AND r.admission_date <= e.discharge_date + 30)) * 100.0 / count(*), 2) AS readmission_rate_pct
FROM encounters AS e
JOIN specialties AS s ON e.specialty_id = s.specialty_id
WHERE e.discharge_date IS NOT NULL
GROUP BY s.specialty_name
ORDER BY readmission_rate_pct DESC;
\endif

-- question 3b: the same definition, as a join instead of a correlated
--   subquery, so readmissions are found in one pass
-- discharged: the closed encounters, the base of the rate
-- readmitted: each discharge joined to the same patient's later encounters
--   within 30 days; DISTINCT counts a discharge once even if two readmissions
--   follow it
-- the final SELECT counts discharges per specialty, and the LEFT JOIN counts
--   how many of them were readmitted
-- result on the sample: evidence/01_as_is_results_sample.txt
 WITH discharged AS
    (SELECT encounter_id,
            patient_id,
            specialty_id,
            discharge_date
     FROM encounters
     WHERE discharge_date IS NOT NULL),
      readmitted AS
    (SELECT DISTINCT d.encounter_id
     FROM discharged AS d
     JOIN encounters AS r ON r.patient_id = d.patient_id
     AND r.admission_date > d.discharge_date
     AND r.admission_date <= d.discharge_date + 30)
SELECT s.specialty_name,
       count(*) AS discharges,
       count(rd.encounter_id) AS readmissions,
       round(count(rd.encounter_id) * 100.0 / count(*), 2) AS readmission_rate_pct
FROM discharged AS d
JOIN specialties AS s ON d.specialty_id = s.specialty_id
LEFT JOIN readmitted AS rd ON rd.encounter_id = d.encounter_id
GROUP BY s.specialty_name
ORDER BY readmission_rate_pct DESC;

-- question 4: where does the money come from?
-- what it does: totals bills by specialty and by the month each bill was
--   issued, showing both the amount charged and the amount paid
-- what it doesn't do: decide which of charged or paid counts as revenue; that
--   is a question for Dr Mensah, so both are shown
-- known faults:
--   the inner join drops the 311 bills whose encounter doesn't exist (check 2),
--   so these totals fall short of total billed revenue
--   421 encounters have more than one bill (check 5); summing bills is correct,
--   but a count of encounters from this join would be inflated
--   specialty comes from encounters.specialty_id, the front end's copy (check 4b)
--   a bill issued in a later month than the visit counts in the month it was billed
-- result: 288 rows on the sample (12 specialties x 24 months)

SELECT s.specialty_name,
       date_trunc('month', b.billed_at) AS month,
       count(*) AS bills,
       sum(b.charge_amount) AS charged,
       sum(b.paid_amount) AS paid
FROM billing AS b
JOIN encounters AS e ON b.encounter_id = e.encounter_id
JOIN specialties AS s ON e.specialty_id = s.specialty_id
GROUP BY s.specialty_name,
         month
ORDER BY s.specialty_name,
         month;