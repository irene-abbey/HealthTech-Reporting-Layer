# ADR-001: One row per encounter in the central table, and one row per bill for revenue

- **Status:** Accepted
- **Date:** 3 December 2026
- **Files:** `sql/reporting/` (from Part 3), `docs/diagrams/reporting-erd.md`

## Context

Dr Mensah's four questions are about visits and money:

1. Encounters and distinct patients by specialty, visit type and month.
2. Diagnosis and procedure combinations.
3. 30-day readmission rate by specialty.
4. Revenue by specialty and month.

The clinical schema records care one transaction at a time, across eight tables with no declared relationships. Answered from it directly, question 2 takes 13.6 seconds at next year's size and the first draft of question 3 doesn't finish in a minute (`docs/data-diagnosis.md`). The reporting layer needs a central table that all four questions can be answered from, without joining the clinical tables at report time.

What one row of that table means, its grain, decides what it can answer and what it gets wrong. Three facts from the diagnosis constrain it:

- An encounter can have several diagnoses and several procedures, so any row smaller than an encounter repeats it.
- 421 encounters have more than one bill, and 311 bills have no encounter (checks 5 and 2), so encounters and bills don't line up one to one.
- Readmission compares one encounter with the same patient's next one, so each encounter has to be a row.

## Options considered

- **One row per encounter (chosen for the central table).** The smallest unit all of questions 1 and 3 are about. Counting rows counts encounters; counting distinct patients counts patients; the readmission flag sits on the encounter it describes. Diagnoses and procedures attach through bridge tables (ADR-002), so they don't multiply the rows.
- **One row per diagnosis and procedure pair:** rejected. An encounter with 2 diagnoses and 3 procedures becomes 6 rows, so question 1 would count it 6 times unless every report remembered to count distinct encounters. That is the trap the as-is question 2 falls into, built into the table.
- **One row per specialty per month (a summary as the central table):** rejected as the central table, kept as a summary (ADR-003, Part 3). It answers question 1 instantly but can't answer anything it wasn't built for, such as volume by department or by age group, and distinct patients can't be added up across months, so a quarterly figure would be wrong.
- **One row per bill as the only fact table:** rejected. Encounters with no bill would disappear from questions 1 to 3, and an encounter with two bills would count twice.

## Decision

Two fact tables, each at its own grain, sharing the same dimensions:

| Table | One row means | Answers |
|---|---|---|
| `fact_encounter` | one encounter, as recorded in `clinical.encounters` | questions 1, 2 (through the bridges) and 3 |
| `fact_billing` | one bill, as recorded in `clinical.billing` | question 4 |

`fact_encounter` keeps `encounter_id` from the clinical system as its key, so any row can be traced back to its source.

Revenue gets its own table because money is recorded per bill. Putting bills on the encounter row would mean either adding up the 421 encounters' bills into one figure, losing the billing month of each, or repeating the encounter once per bill. A bill whose encounter doesn't exist stays in `fact_billing` under Unknown specialty, so total revenue is still right (check 2: 636,177.56, 0.24% of charges).

### What each row carries

- **Specialty:** the encounter's own `specialty_id` when it is filled in, otherwise the provider's, otherwise Unknown; a `specialty_source` column records which. On this extract every encounter has its own (check 4a), but the rule holds if that changes. The 1,397 encounters whose specialty differs from their provider's (check 4b) are reported under the encounter's own, the specialty recorded for that visit.
- **Readmission:** two flags, both pre-computed at refresh. `readmitted_30d` follows the brief's definition: a discharge followed by a new encounter for the same patient within 30 days. `readmitted_30d_inpatient` counts only inpatient discharges followed by an inpatient admission, closer to how readmission penalties are usually measured. Showing both lets Dr Mensah see how much the definition moves the rate.
- **Provider:** the version of the provider valid on the admission date (ADR-004, Part 3), so the department is the one at the time of the visit.
- **Unknown rows:** every dimension has one, so an encounter with a missing patient (95, check 1) or a bill with no encounter is still counted, never dropped by a join.

## Consequences

- Question 1 is a count over `fact_encounter`; question 3 is an average of a flag; neither joins anything at report time beyond small dimensions.
- Question 2 needs the bridges, so it is pre-computed as a summary (ADR-003).
- Questions about encounters and money together (revenue per encounter, say) join the two fact tables on `encounter_id`. Because one encounter can have several bills, such a report must add up bills, never count encounters through that join, the same rule as in the as-is diagnosis.
- At next year's growth, `fact_encounter` grows one row per encounter: about 1.7 million rows at factor 12, small for PostgreSQL.
