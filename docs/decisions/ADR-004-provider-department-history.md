# ADR-004: Provider department history as a Type 2 dimension, recovered from encounters where possible

- **Status:** Accepted
- **Date:** 3 December 2026
- **Files:** `sql/reporting/03_provider_history.sql`, `sql/reporting/04_load_facts.sql`, `sql/reporting/tests.sql` (part C)

## Context

Compliance requires that reports about the past show where a provider was at the time, not where they are today. The clinical system keeps only the current department (`providers.department_id`): when a provider moves, the old value is overwritten. The brief asks for history to be tracked from now on, and for a plain answer on how much of the past can be recovered.

What the extract holds (sample, `healthtech`):

- Encounters run from 1 September 2024 to 31 August 2026.
- `encounters.department_id` is recorded from **1 July 2025** onwards, and empty on every encounter before it: 57,434 encounters (41.4%, check 3), the first 10 of the 24 months.
- Every one of the 318 providers has encounters after 1 July 2025, and for all 318 the department of their latest encounter is the department `providers` holds today.

## Options considered

- **Type 1 (overwrite, as the clinical system does):** rejected. It is the problem compliance flagged.
- **A separate history table of moves, joined by date in each report:** works, but every report has to repeat the date-range join, and one that forgets it silently reports today's department.
- **Type 2 dimension (chosen):** one row per provider per department period, with `valid_from`, `valid_to` and `is_current`. Each encounter is linked to the version valid on its admission date when the facts are loaded, so every report gets the department at the time without knowing how.
- **Department only on the encounter, no provider history:** rejected. Before July 2025 encounters have no department, so the provider's history is the only source for those months, and future questions about providers (headcount per department per month, say) need it too.

## Decision

`dim_provider` holds one row per provider per period. Each row says where its information came from, in `history_source`:

| history_source | Period | How it is known |
|---|---|---|
| `inferred from encounters` | 1 July 2025 to the last refresh | The department of most of the provider's encounters each month. Months in a row with the same department become one period. |
| `assumed` | hire date to 30 June 2025 | Nothing records it. The provider is assumed to have been in the department of their first recorded month. |
| `observed at refresh` | from the day a change is seen | Each nightly refresh compares `providers.department_id` with the provider's current row; when it differs, the current row is closed that day and a new one opens. |
| `unknown` | | One row for encounters whose provider doesn't exist (240 on the sample). |

- **The back-fill runs once**, the first time the layer is built. After that, `dim_provider` is never rebuilt: rebuilding it would throw away the changes observed since. The fact tables are rebuilt each night, and look up the version valid on each admission date.
- **On the encounter itself**, the department recorded on the encounter wins when there is one (from July 2025); only before that does the fact take the provider's department from `dim_provider`.
- **Monthly majority, not every encounter:** 364 encounters after the upgrade (0.45% of 81,254) are recorded in a department other than the provider's main one that month, typically a few visits a month. These look like covering shifts, not moves: the provider returns to their department the next week. Reading them as moves would create hundreds of one-week periods. They are not errors: the encounter keeps its own recorded department.

## How much history is recoverable

**From 1 July 2025: recovered, high confidence.** Each encounter records its department, so the department at the time of every visit is known exactly, and each provider's periods follow from it. 29 of the 318 providers (9.1%) moved department once in those 14 months; none moved twice. The evidence that the recorded departments are reliable: for all 318 providers, the department of their latest encounter matches `providers.department_id` today.

**Before 1 July 2025: lost; partially reconstructed by assumption, low to medium confidence.** Nothing records a provider's department in those 10 months. The layer assumes each provider was where they were first recorded in July 2025. How wrong that can be: if providers moved at the rate seen afterwards (29 in 14 months), about 21 of them moved during the unrecorded 10 months, and for each of those the assumed department is wrong for part of the period. That puts roughly 6 to 7% of the 57,434 earlier encounters (about 3,800) under the wrong department in any report by department before July 2025. Which encounters they are can't be identified from this extract.

**What could recover more:** the clinical system's own audit log or backups of `providers` from before July 2025, or HR records of transfers. Any of them could replace the assumed rows, and the `history_source` column would show which periods were corrected.

## Evidence

- `tests.sql` part C: every provider has exactly one current row (C1); each provider's periods follow on with no gap or overlap (C2); every current row matches `clinical.providers` (C3); every encounter points at the version valid on its admission date (C4).
- Change tracking was checked on a test copy: a provider's department changed in `clinical.providers` (inside a transaction that was then rolled back) closed their current row that day and opened an `observed at refresh` row. Nothing in the real clinical tables was changed.

## Consequences

- Reports by department are exact from July 2025, and approximate before it, and the row says which. A report spanning the upgrade should say so; the client memo does.
- If the nightly refresh doesn't run for a few days and a provider moves twice in that time, only the latest department is seen. The `refresh_log` table shows any missed nights.
- Specialty changes are tracked the same way, though none occurs in the extract.
