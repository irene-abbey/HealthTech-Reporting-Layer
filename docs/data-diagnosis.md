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
    - `encounters.patient_id`: never empty in this extract, but 95 encounters point at a patient who doesn't exist (check 1), with the same effect. The encounter still counts in encounter volume (question 1) and its bills in revenue (question 4), but it can't count as a distinct patient (question 1) or be followed to a readmission (question 3). Reports count it and state how many have no patient.
    - `encounters.specialty_id`: never empty in this extract (check 4a: 0), though the front end writes it, so it could be in future; the data-quality watch checks it nightly (DQ03). The encounter can't be placed by specialty in questions 1, 3 and 4. Reports group it under Unknown specialty, so totals still add up.
    - `encounters.department_id`: empty on every encounter before the system upgrade on 1 July 2025 (check 3: 57,434, 41.4%). Any breakdown by department covers only the period after the upgrade. Reports show department only from the upgrade date and state that date.
    - `encounters.discharge_date`: empty where the encounter was never closed (565 on the sample). A 30-day readmission is measured from discharge, so an open encounter can't start one (question 3). Reports leave open encounters out of the readmission base and state how many were left out.
    - `billing.encounter_id`: never empty in this extract, but 311 bills point at an encounter that doesn't exist (check 2), with the same effect. The bill can still be given a month from `billed_at`, but not a specialty (question 4). Reports keep it in total revenue under Unknown specialty, so revenue isn't lost.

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

## The four questions as-is: timings

Measured on 3 December 2026 with `scripts/run_diagnosis.ps1`: PostgreSQL 16 in Docker (one CPU, 1 GB of memory, default settings), the clinical schema as loaded, no indexes beyond the primary keys. Each question ran once straight after a database restart (cold), then five more times (warm); the table shows the cold time and the median of the five warm times. Every statement was stopped at 60 seconds. Raw output: `evidence/01_as_is_timings_x4.txt` and `_x12.txt`.

| Question | Factor 4 (default): cold | Factor 4: warm median | Factor 12 (3×): cold | Factor 12: warm median |
|---|---|---|---|---|
| 1. Monthly volume by specialty | 1.25 s | 1.30 s | 5.59 s | 4.80 s |
| 2. Diagnosis and procedure pairs | 4.30 s | 3.60 s | 16.45 s | 13.58 s |
| 3a. Readmission rate, first draft (subquery per discharge) | did not finish in 60 s | did not finish in 60 s | did not finish in 60 s | did not finish in 60 s |
| 3b. Readmission rate, same definition as a join | 1.08 s | 0.96 s | 3.01 s | 3.02 s |
| 4. Monthly revenue by specialty | 1.48 s | 0.84 s | 2.55 s | 2.43 s |

Factor 4 is `scale_up.py`'s default: 554,752 encounters, about the half million in the brief. Factor 12 is three times that: 1,664,256 encounters (`evidence/00_load_x4.txt`, `00_load_x12.txt`).

What the timings show:

- **Time grows faster than the data for question 2.** Three times the encounters takes almost four times as long (3.6 s to 13.6 s), because every diagnosis of an encounter is paired with every procedure before anything is counted.
- **The readmission rate, written the way an analyst first writes it, doesn't finish in a minute even at today's size.** It looks up each discharged patient's later visits one discharge at a time. Rewritten as a join, the same answer takes about 1 second at factor 4, but that rewrite still reads every encounter twice each time it runs.
- **Nothing here is fast enough to pull up mid-meeting at next year's size,** and each run reads the whole clinical database: the load the DBA blocks during business hours.
- **Cold means straight after a database restart.** The operating system's file cache isn't cleared by a restart, so cold times are a best case.

## Fault list, ranked by risk

Ranked by what each problem does to the answers Dr Mensah sees: how wrong, how many of the four questions, and whether anyone would notice.

| Rank | Finding | Table and column | Count | Share | Cost if left as is | Check |
|---|---|---|---|---|---|---|
| 1 | Diagnosis codes written two ways, with and without the dot (E11.9 and E119) | `diagnoses.icd10_code` | 17 codes; 15,114 rows in the form without the dot | 5.91% of 255,612 diagnosis rows | Question 2 is silently wrong: 555 pairs as written, 300 once merged, and 5 of the top 10 combinations change. Leadership would be shown a ranking that isn't the real one | check 8 |
| 2 | Encounter's specialty differs from its provider's | `encounters.specialty_id`, `providers.specialty_id` | 1,397 encounters | 1.01% of 138,688 | Questions 1, 3 and 4 give different answers depending on which column a report uses; specialties near each other in readmission rate (23.3% to 24.9%, all but one) could swap places | check 4b |
| 3 | No department recorded before the system upgrade | `encounters.department_id` | 57,434 encounters | 41.4% of 138,688 | Department at the time of the visit is unknown for the first 10 of 24 months (before 1 July 2025). Compliance requires reports to show where a provider was at the time; for those months it can only be inferred, not read | check 3 |
| 4 | Diagnoses and procedures that don't fit the patient's recorded sex or age | `diagnoses`, `procedures`, `patients.sex`, `patients.date_of_birth` | Of 12,523 full-term deliveries (O80), 5,107 are on patients recorded as male and 6,678 on patients under 12 or over 55; of 12,603 "liveborn infant" diagnoses (Z38.00), 12,578 are on patients more than 28 days old; 5,492 female-breast cancers (C50.911) on male patients; 139 encounters admitted before the patient was born | 7,738 patients have a delivery, obstetric or female-breast record while recorded as male | Either the sex and birth dates are wrong, or diagnoses are attached to the wrong patients. The share on male patients (about 40%) is close to the share of male patients, which points to codes attached without regard to the patient. The data can't say which field is wrong, so nothing was changed: question 2's combinations are counted as recorded, and any report by sex or age group would be unreliable | Part 4 finding |
| 5 | Patients discharged as deceased who come back within 30 days | `encounters.discharge_disposition` | 738 of 2,679 discharges marked `expired` are followed by a new encounter for the same patient | 27.5% of deaths | Impossible: either the disposition or the patient on the later visit is wrong. Under the brief's definition each counts as a readmission, inflating question 3 | Part 4 finding |
| 6 | Possible duplicate patients: same first name, last name and date of birth | `patients` | 925 patients in 462 groups | 2.28% of 40,520 | One person under two ids counts as two distinct patients in question 1, and a return visit under the other id is a readmission question 3 misses. Possible, not proven: two people can share a name and birthday. Found while building the layer | Part 3; DQ10 |
| 7 | Encounters discharged before they were admitted | `encounters.admission_date`, `discharge_date` | 180 encounters | 0.13% of 138,688 | Impossible stays. The as-is readmission query counts 133 of them as their own readmission (an encounter admitted after its own discharge date matches itself), inflating question 3's count from 33,226 to 33,359. The layer excludes the self-match. Found while building the layer | Part 3; DQ08 |
| 8 | More than one primary diagnosis per encounter | `diagnoses.is_primary` | 1,515 encounters; 1,517 extra primaries | 1.09% of 138,688 | Any report of primary diagnosis by procedure counts these encounters twice. Question 2 as written counts every diagnosis, so it is not affected today | check 6 |
| 9 | Bills whose encounter doesn't exist | `billing.encounter_id` | 311 bills, 636,177.56 charged | 0.24% of all charges | Revenue by specialty falls short of total revenue by this amount unless the bills are kept under Unknown specialty; the as-is query drops them | check 2 |
| 10 | Encounters whose provider doesn't exist | `encounters.provider_id` | 240 encounters, pointing at 218 ids | 0.17% of 138,688 | Counted under Unknown provider. Doesn't change the four questions (specialty comes from the encounter), but any report by provider or by department before July 2025 loses them. Found while building the layer | Part 3; DQ05 |
| 11 | Encounters whose patient doesn't exist | `encounters.patient_id` | 95 encounters | 0.07% of 138,688 | Each counts as a distinct patient who can't be traced, and can't be followed to a readmission | check 1 |
| 12 | More than one bill per encounter | `billing.encounter_id` | 421 encounters | 0.30% of 138,688 | Probably not a fault: one visit can be billed more than once. It only misleads a report that counts encounters through the billing join; revenue must add up bills | check 5 |
| 13 | Sex written 10 ways | `patients.sex` | F, f, Female, 2, M, m, Male, 1, U and empty | all 40,520 patients | No question uses sex, so nothing is wrong today; any future report by sex would split each group four ways. The layer cleans it to F, M or U and keeps the original | Part 3 |

### Holes in the readmission definition

The brief defines a readmission as "a discharge followed by a new encounter for the same patient within 30 days", and asks whether that has holes. It does. Measured on the sample:

| Hole | Effect |
|---|---|
| **Planned follow-ups count.** Any new encounter counts, including a booked outpatient check-up | The rate is about 24% for every specialty. Counting only inpatient discharges followed by an inpatient admission, closer to how readmission penalties are usually measured, gives 7.9%. The layer stores both (ADR-001). |
| **Same-day returns are missed.** Dates have no time, and "followed by" means admitted after the discharge date | 2,223 discharges have a new encounter for the same patient on the day of discharge, not counted. Some are readmissions, some transfers; the data can't tell which. |
| **Open encounters are left out.** No discharge date, no discharge | 565 encounters (0.41%). |
| **A readmission to another specialty counts against the first.** | The rate measures where patients leave from, not where they come back to. Neither is wrong, but the meeting should know which. |
| **Duplicate patients hide readmissions.** | See finding 6: 925 patients may be one person under two ids. |
| **Impossible stays match themselves.** | See finding 7: 133 discharges counted as their own readmission in the as-is query. |
| **Transfers, planned returns and deaths all count.** `discharge_disposition` records how each patient left | Of the discharges counted as readmitted, 1,957 left as `transferred`, 1,648 as `planned_readmission`, and 738 as `expired` (see finding 5). Excluding those three gives 23.61% instead of 24.06%. The layer doesn't exclude them yet: that is the first change to make once the definition is decided (README, Maintenance). |

### Checked and found sound

Not everything that looks risky is wrong. These were checked because the schema allows a problem, and none was found:

- **Empty specialty** (check 4a): `encounters.specialty_id` is filled in on every encounter, so no encounter is dropped from questions 1, 3 and 4 for want of one.
- **Visit type spellings** (check 7): `visit_type` is free text, but only outpatient, inpatient and emergency occur, so question 1's split by visit type is reliable.
