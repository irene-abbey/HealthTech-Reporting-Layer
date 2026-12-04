-- 08_data_quality.sql
-- The data-quality watch: re-runs the diagnosis's key checks on every
--   refresh, keeps each night's results, and shows what changed since the
--   night before. The improvement beyond the brief: docs/improvement.md.
-- Two parts, both safe to run again:
--   1. Tables and the view, created if missing (run by run_all.sql).
--   2. Tonight's results, recorded by refresh.sql after each refresh, inside
--      its transaction, so a night's figures and its checks always match.
-- Reads clinical and reporting; writes only reporting.

SET search_path TO reporting;


-- 1. What is checked, and what each night found ------------------------------

-- One row per check: what it looks for, which question it threatens, and the
--   finding in docs/data-diagnosis.md it comes from. Anyone can read why a
--   check exists without asking the analyst who wrote it.
CREATE TABLE IF NOT EXISTS data_quality_check (
    check_code      text PRIMARY KEY,
    description     text NOT NULL,
    affects         text NOT NULL,
    diagnosis_ref   text NOT NULL
);

-- One row per check per refresh.
CREATE TABLE IF NOT EXISTS data_quality_result (
    refresh_id    integer NOT NULL REFERENCES refresh_log (refresh_id),
    check_code    text NOT NULL REFERENCES data_quality_check (check_code),
    problem_rows  bigint NOT NULL,
    total_rows    bigint NOT NULL,
    PRIMARY KEY (refresh_id, check_code)
);

INSERT INTO data_quality_check (check_code, description, affects, diagnosis_ref) VALUES
    ('DQ01', 'Diagnosis codes written more than one way (E11.9 and E119)',
             'question 2: splits pairs and changes the top 10', 'check 8'),
    ('DQ02', 'Encounters whose specialty differs from their provider''s',
             'questions 1, 3 and 4: the answer depends on which column is used', 'check 4b'),
    ('DQ03', 'Encounters with no specialty of their own',
             'questions 1, 3 and 4: counted under the provider''s specialty instead', 'check 4a'),
    ('DQ04', 'Encounters whose patient is not in the patient register',
             'questions 1 and 3: counted, but can''t be traced to a person', 'check 1'),
    ('DQ05', 'Encounters whose provider does not exist',
             'provider and department reports: counted under Unknown provider', 'Part 3 finding'),
    ('DQ06', 'Bills whose encounter does not exist',
             'question 4: revenue by specialty falls short unless kept under Unknown', 'check 2'),
    ('DQ07', 'Encounters with more than one primary diagnosis',
             'any report of primary diagnoses: counts the encounter twice', 'check 6'),
    ('DQ08', 'Encounters discharged before they were admitted',
             'question 3: impossible stays; the layer stops them counting as their own readmission', 'Part 3 finding'),
    ('DQ09', 'Encounters since 1 July 2025 with no department recorded',
             'provider history: should be none since the upgrade; any means the recording broke', 'check 3'),
    ('DQ10', 'Patients sharing a name and date of birth with another patient',
             'questions 1 and 3: one person under two ids is two patients, and their readmissions are missed', 'Part 3 finding'),
    ('DQ11', 'Encounters with a visit type other than outpatient, inpatient or emergency',
             'question 1: a new spelling would split the visit-type counts', 'check 7')
ON CONFLICT (check_code) DO UPDATE
    SET description   = EXCLUDED.description,
        affects       = EXCLUDED.affects,
        diagnosis_ref = EXCLUDED.diagnosis_ref;

-- The latest refresh against the one before: what Dr Mensah's team reads
--   first thing. status says whether each problem is new, worse, better,
--   unchanged, or clear.
CREATE OR REPLACE VIEW data_quality_latest AS
WITH runs AS (
    SELECT refresh_id,
           row_number() OVER (ORDER BY refresh_id DESC) AS age
    FROM (SELECT DISTINCT refresh_id FROM data_quality_result) AS r
),
latest AS (
    SELECT r.check_code, r.problem_rows, r.total_rows
    FROM data_quality_result AS r JOIN runs USING (refresh_id) WHERE runs.age = 1
),
previous AS (
    SELECT r.check_code, r.problem_rows
    FROM data_quality_result AS r JOIN runs USING (refresh_id) WHERE runs.age = 2
)
SELECT c.check_code,
       c.description,
       l.problem_rows,
       l.total_rows,
       round(100.0 * l.problem_rows / nullif(l.total_rows, 0), 2) AS problem_pct,
       p.problem_rows AS previous_problem_rows,
       CASE
           WHEN l.problem_rows = 0 AND coalesce(p.problem_rows, 0) = 0 THEN 'clear'
           WHEN p.problem_rows IS NULL THEN 'first run'
           WHEN p.problem_rows = 0 THEN 'new problem'
           WHEN l.problem_rows > p.problem_rows THEN 'worse'
           WHEN l.problem_rows < p.problem_rows THEN 'better'
           ELSE 'unchanged'
       END AS status,
       c.affects,
       c.diagnosis_ref
FROM data_quality_check AS c
JOIN latest AS l USING (check_code)
LEFT JOIN previous AS p USING (check_code)
ORDER BY c.check_code;
