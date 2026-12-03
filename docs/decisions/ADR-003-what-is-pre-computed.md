# ADR-003: Pre-compute the four answers as materialized views, rebuilt each night

- **Status:** Accepted
- **Date:** 3 December 2026
- **Files:** `sql/reporting/05_summaries.sql`, `sql/reporting/04_load_facts.sql`, `sql/reporting/refresh.sql`

## Context

The four questions must answer "fast enough to pull up mid-meeting". Against the clinical schema, at next year's size (factor 12), question 1 takes 4.8 seconds, question 2 takes 13.6 seconds, and the first draft of question 3 doesn't finish in a minute (`docs/data-diagnosis.md`). Even a well-written readmission query reads every encounter twice each time it runs.

The star schema alone (ADR-001, ADR-002) removes the clinical joins, but a question still has to read every encounter, or pair every diagnosis with every procedure, each time it is asked. The answers change only when the data changes, which is once a night (the refresh).

## Options considered

- **Nothing pre-computed; query the star schema each time:** rejected for questions 2 and 3. Question 2 would still pair three million bridge rows at factor 12, and question 3 would still join each discharge to the patient's later visits.
- **Summary tables filled by the refresh:** would work, but every table needs its own `INSERT` and its own `TRUNCATE`, so the definition of each answer and the code that fills it live in two places that can drift apart.
- **Materialized views (chosen):** each is a saved query that also stores its result. The definition is the view; `REFRESH MATERIALIZED VIEW` recomputes it. One place to read, one command to update.
- **Pre-compute everything, including every possible grouping:** rejected. Each extra summary is more to refresh and explain, for questions nobody has asked. Anything else can still be asked of the star schema directly, in seconds.

## Decision

Two kinds of pre-computing:

**1. The readmission flags, on each encounter row** (`04_load_facts.sql`). Whether a discharge was followed by a readmission within 30 days is the expensive part of question 3, and it's a fact about that one encounter. It is worked out once per refresh, with the encounters copied into an indexed temporary table, and stored as two columns on `fact_encounter`: `readmitted_30d` (the brief's definition) and `readmitted_30d_inpatient` (inpatient to inpatient). Any report can then filter or group by it without repeating the work.

**2. One materialized view per question** (`05_summaries.sql`):

| View | One row per | Rows on the sample |
|---|---|---|
| `q1_monthly_volume` | specialty, month, visit type | 864 |
| `q2_diagnosis_procedure_pairs` | diagnosis and procedure pair | 300 |
| `q3_readmission_by_specialty` | specialty (both definitions side by side) | 12 |
| `q4_monthly_revenue` | specialty and month of billing | 288 (plus Unknown) |

Two choices inside them:

- **Question 1 is stored per month, not per quarter or year.** Distinct patients can't be added up: a patient seen in March and in April is one patient in each month, and still one across both. A quarterly figure must be counted again from `fact_encounter`, which takes about 2 seconds at factor 4 and 8 at factor 12 (`docs/measurement-report.md`).
- **Question 3 shows both definitions in one row.** On the sample the brief's definition gives about 24% for every specialty; inpatient to inpatient gives 7.9% overall. Showing them together lets Dr Mensah see how much the definition moves the number before the penalty year starts.

## Evidence

Measured on the brief's server (`docs/measurement-report.md`). Reading each view takes about a millisecond at both factor 4 and factor 12. Without the views, the same questions from the star schema take 0.9 to 7.7 seconds at factor 12, and question 1 is slower than against the clinical tables (7.7 s against 4.8 s): on a one-CPU server with default memory, the shape of the data alone doesn't make the answers fast; pre-computing does. The refresh that fills the views took 4 minutes 45 seconds at factor 12; it runs at night, when nobody is waiting.

## Consequences

- The answers are as fresh as the last refresh: each night's data, not each minute's. For monthly leadership reports that is enough; if Dr Mensah needs today's figures, the refresh can be run by hand (`refresh.sql`): about a minute and a half at today's size.
- `REFRESH MATERIALIZED VIEW` locks each view while it runs. It runs inside the nightly transaction, so a reader at 02:00 waits a moment and then sees the new figures, never a half-built one. If the layer is ever refreshed during the day, `REFRESH ... CONCURRENTLY` (with a unique index on each view) would let readers carry on meanwhile.
- A new question means a new view, written the same way, and one more line in `refresh.sql`.
