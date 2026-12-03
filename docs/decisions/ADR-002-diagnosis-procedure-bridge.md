# ADR-002: Diagnoses and procedures attach to encounters through bridge tables

- **Status:** Accepted
- **Date:** 3 December 2026
- **Files:** `sql/reporting/` (from Part 3)

## Context

Question 2 asks which conditions and treatments go together. One encounter can have many diagnoses and many procedures, and one diagnosis or procedure code appears on many encounters: a many-to-many relationship on both sides.

The as-is query joins every diagnosis of an encounter to every procedure of the same encounter. An encounter with 2 diagnoses and 3 procedures becomes 6 rows before anything is counted. At factor 12 that takes 13.6 seconds, and time grows faster than the data (3.6 s at factor 4). The diagnosis also found that 17 codes are written two ways, with and without the dot, which splits 300 real pairs into 555 (check 8).

## Options considered

- **Bridge tables (chosen):** `bridge_encounter_diagnosis` (one row per encounter and diagnosis) and `bridge_encounter_procedure` (one row per encounter and procedure). `fact_encounter` stays one row per encounter; the bridges say which codes belong to it.
- **Diagnosis and procedure columns on the fact row** (primary diagnosis, first procedure): rejected. Encounters have several of each, so most combinations would be lost, and 1,515 encounters have more than one primary diagnosis (check 6), so even "the" primary isn't one value.
- **An array of codes on the fact row:** rejected. Counting pairs would mean unpacking the arrays every time, the same work as the as-is join, and it hides the relationship from anyone reading the table.
- **One fact row per diagnosis and procedure pair:** rejected for the reasons in ADR-001: it multiplies every count of encounters.

## Decision

- **Count combinations, not sums of money.** Question 2 asks how often a diagnosis and a procedure occur together. No money is involved, so nothing has to be split across diagnoses, and no weighting factor is needed on the bridges.
- **What is counted:** distinct encounters per diagnosis and procedure pair. A diagnosis or procedure recorded twice in one encounter is one row in the bridge, so it counts once.
- **Codes are cleaned once, at load:** `dim_diagnosis` stores each code in one form (trimmed, upper case, matched without the dot), so E11.9 and E119 become one diagnosis and question 2 shows 300 pairs, not 555. The code as written in the clinical system is kept alongside it for tracing.
- **Primary flag:** kept on `bridge_encounter_diagnosis`, so a later question about primary diagnoses only can filter on it. Where an encounter has two primaries for the same code they become one row.
- **Pre-computed:** the pair counts are built into a summary at refresh (ADR-003), so question 2 doesn't repeat the pairing at report time.
- **Filtering by diagnosis** (for questions that total money or encounters for one condition) goes through the bridge with `EXISTS`, so an encounter with that diagnosis counts once, however many other diagnoses it has.

## Consequences

- Question 2 reads a summary of about 300 rows instead of pairing a million diagnosis rows with procedures.
- Cleaning codes at load means the reporting layer and the clinical system can disagree about how a code is written. The bridge keeps the original so a figure can be traced back.
- If a future question needs money by diagnosis, the bridge would need a weighting factor (for example 1 divided by the number of diagnoses on the encounter) so revenue isn't counted once per diagnosis. Not needed for the four questions.
