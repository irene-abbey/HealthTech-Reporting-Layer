# Data diagnosis: HealthTech clinical extract

Database: the sample load (`healthtech`), loaded with `M04_Resources/load.sql`.
Checks: `sql/diagnosis/02_integrity_checks.sql`. Output: `evidence/02_integrity_checks.txt`.

Dr Mensah's four questions, referred to by number below:
1. Monthly volume by specialty: encounters and distinct patients, by visit type.
2. Diagnosis and procedure combinations.
3. 30-day readmission rate by specialty.
4. Revenue by specialty by month.

## What the schema permits

From `M04_Resources/schema.sql`, before querying. One line per question.

1. **Which relationships are declared?**
No relationships are declared. Ten links are implied by column names, such as `providers.specialty_id`, and `encounters.patient_id` and `encounters.provider_id`, but no foreign key enforces them, so a child row can point at a parent that doesn't exist, or at nothing.

2. **Which columns can be empty?**
Every column except the primary keys can be empty. The empty values that matter for the four questions:
    - `encounters.patient_id`: when, unknown until queried. The encounter still counts in encounter volume (question 1) and its bills in revenue (question 4), but it can't count as a distinct patient (question 1) or be followed to a readmission (question 3). Reports count it and state how many have no patient.
    - `encounters.specialty_id`: when, unknown until queried, since the front end writes it. The encounter can't be placed by specialty in questions 1, 3 and 4. Reports group it under Unknown specialty, so totals still add up.
    - `encounters.department_id`: empty before a system upgrade partway through the extract. Any breakdown by department covers only the period after the upgrade. Reports show department only from the upgrade date and state that date.
    - `encounters.discharge_date`: empty where the encounter was never closed. A 30-day readmission is measured from discharge, so an open encounter can't start one (question 3). Reports leave open encounters out of the readmission base and state how many were left out.
    - `billing.encounter_id`: when, unknown until queried. The bill can still be given a month from `billed_at`, but not a specialty (question 4). Reports keep it in total revenue under Unknown specialty, so revenue isn't lost.

3. **Which values are free text?**
Every text column (20 in all) is free text; no CHECK constraint limits any of them. The ones a report groups or filters by:
    - `diagnoses.icd10_code`: entered by hand in more than one system. One diagnosis can appear under two spellings, so question 2 splits one combination into two and undercounts both.
    - `encounters.visit_type`: three values are listed in a comment, but nothing enforces them. A second spelling splits question 1's counts by visit type, and a filter on exactly inpatient misses the other spellings.
    - `patients.sex`: coded differently by different systems. No question uses it, but any breakdown by sex would split.
    - `billing.payer_type`, `billing.payment_status` and `encounters.discharge_disposition`: not used by the four questions as written. A filter on them would have the same problem.

4. **Is any fact stored twice?**
Yes, in five places. A foreign key such as `encounters.patient_id` is a reference, not a copy; these are copies, so each pair can disagree and nothing says which one wins:
    - `encounters.specialty_id`: a copy of the provider's specialty (`providers.specialty_id`), written by the front end. If the two disagree, questions 1, 3 and 4 give different answers depending on which column the report uses.
    - `departments.hospital_name`: repeated on every department of the same hospital, so two departments of one hospital could spell it differently. No question groups by hospital, so the cost is low.
    - `diagnoses.icd10_description` and `procedures.cpt_description`: stored on every row beside the code, so one code can carry two descriptions. Reports should group by the code, not the description.
    - `procedures.provider_id` and `encounters.provider_id`: both name a provider for the same encounter. A procedure can be performed by someone other than the encounter's main provider, so a difference may be correct rather than a fault.
    - `encounters.department_id` and `providers.department_id`: the department at the visit, and the provider's department now. They differ whenever a provider has moved.

5. **What is unique, and what only looks unique?**
Only the primary keys are unique. They guarantee one row per id, not one row per real thing:
    - **Patients:** the same person can be entered twice with two `patient_id`s. Distinct patients in question 1 would be overcounted, and a readmission split across the two ids would be missed in question 3.
    - **Encounters:** the same visit can be entered twice with two `encounter_id`s, so it counts twice in question 1.
    - **Bills per encounter:** nothing stops one encounter having several bills, and the brief says one encounter isn't always one bill. A join from encounters to billing repeats the encounter once per bill, which inflates question 1's counts if they're taken from that join, and question 4 must add up the bills, not count encounters.
    - **Primary diagnoses per encounter:** nothing stops an encounter having two diagnoses marked `is_primary`, or none. Question 2 would count it in two combinations, or in none.

6. **What does the schema say about time?**
It keeps almost no history, and it records days, not times:
    - `providers.department_id`: current department only. When a provider moves, the old department is overwritten, so every past encounter reported by the provider's department moves with them. This is why the reporting layer needs a provider department history (Type 2).
    - `encounters.department_id`: never recorded before the system upgrade. Department at the visit exists only from the upgrade onwards; before it, the only source is the provider's department now, which may be wrong for that date.
    - `encounters.discharge_date`: empty while the encounter is open. Nothing is lost, but there is no discharge to measure 30 days from, so an open encounter can't start a readmission window (question 3).
    - Every time column is a `date`, with no time of day. Two encounters for one patient on the same day can't be put in order, so question 3 can't tell a same-day readmission from a transfer.

## Queries for the three biggest risks

Written before running; run on 1 December 2026 as checks 4 to 6 in `sql/diagnosis/02_integrity_checks.sql`. Results in the fault list below.

### Risk 1: specialty copy disagrees

- **What could go wrong:** the same encounter is counted under a different specialty depending on which column a report uses, so monthly volume (question 1), readmission rate (question 3) and revenue (question 4) by specialty disagree between reports.
- **Query:** includes encounters whose own `specialty_id` is empty; the inner join leaves out encounters whose provider doesn't exist.

    ```sql
    SELECT count(*) AS specialty_copy_disagrees
    FROM encounters
    JOIN providers ON encounters.provider_id = providers.provider_id
    WHERE encounters.specialty_id IS DISTINCT FROM providers.specialty_id;
    ```

### Risk 2: more than one bill per encounter

- **What could go wrong:** a join from encounters to billing repeats each encounter once per bill, so encounter counts taken from that join are inflated, and revenue in question 4 must add up bills rather than count encounters.
- **Query:**

    ```sql
    SELECT count(*) AS encounters_with_more_than_one_bill
    FROM (
        SELECT encounter_id
        FROM billing
        WHERE encounter_id IS NOT NULL
        GROUP BY encounter_id
        HAVING count(*) > 1
    ) AS multiple_bills;
    ```

### Risk 3: more than one primary diagnosis per encounter

- **What could go wrong:** an encounter with two primary diagnoses is counted in two diagnosis and procedure combinations (question 2), so the combinations add up to more than the encounters behind them.
- **Query:**

    ```sql
    SELECT count(*) AS encounters_with_more_than_one_primary_diagnosis
    FROM (
        SELECT encounter_id
        FROM diagnoses
        WHERE is_primary
        GROUP BY encounter_id
        HAVING count(*) > 1
    ) AS multiple_primary_diagnoses;
    ```

## Fault list, ranked by risk

| Rank | Finding | Table and column | Count | Share | Cost if left as is | Check |
|---|---|---|---|---|---|---|
| | Encounters whose patient doesn't exist | `encounters.patient_id` | 95 | 0.07% of 138,688 | <cost> | check 1 |
| | Bills whose encounter doesn't exist | `billing.encounter_id` | 311 | 0.23% of 136,612 | <cost> | check 2 |
| | Encounters with no department | `encounters.department_id` | 57,434 | 41.4% of 138,688 | <cost> | check 3 |
| | Encounters whose specialty differs from their provider's, or is empty | `encounters.specialty_id`, `providers.specialty_id` | 1,397 | 1.01% of 138,688 | <cost> | check 4 |
| | Encounters with more than one bill | `billing.encounter_id` | 421 | 0.30% of 138,688 | <cost> | check 5 |
| | Encounters with more than one primary diagnosis | `diagnoses.is_primary` | 1,515 | 1.09% of 138,688 | <cost> | check 6 |

Rank and cost are filled in once all findings are measured. Check 4 is split into empty and different on 2 December.