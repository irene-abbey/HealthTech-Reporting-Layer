30 November 2026

I think a separate schema would help here. Since the clinical data can't be touched, we can query the reporting tables in the same database without touching the clinical ones. I'm not sure whether a separate schema or a separate database would help more.

## Grain (1 December 2026)

- Question 1: one row per encounter. It's atomic, so encounter counts, distinct patients and visit type all come from the same rows.
- Question 2: one row per encounter. Diagnoses and procedures attach through bridge tables, so a combination is counted once per encounter, not once per diagnosis and procedure pair.
- Question 3: one row per encounter, the same fact table as questions 1 and 2. Each row carries its discharge date and a readmitted-within-30-days flag; open encounters have no discharge and are left out of the readmission base.
- Question 4: one row per bill. Revenue is recorded per bill, one encounter can have several bills (421 do), and bills with no encounter (311) still need to count.

## Many-to-many: diagnoses and procedures (2 December 2026)

- Choice: count combinations, not sums of money.
- Why: question 2 asks how often a diagnosis and a procedure occur together; no money is involved, so nothing has to be split across diagnoses.
- What is counted: distinct encounters per diagnosis and procedure pair, so a diagnosis or procedure recorded twice in one encounter counts once. Filtering through the bridge (EXISTS) is kept for questions that total money by diagnosis.