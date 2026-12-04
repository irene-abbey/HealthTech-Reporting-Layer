# Improvement beyond the brief: a nightly data-quality watch

- **Files:** `sql/reporting/08_data_quality.sql` (what is checked, and the view), `sql/reporting/09_record_data_quality.sql` (records each night's results), `sql/reporting/refresh.sql` (runs it), `sql/reporting/tests.sql` (parts D and R)
- **Built and tested:** yes. All tests pass on the sample, factor 4 and factor 12.

## The problem it solves for Dr Mensah

Dr Mensah was told the clinical extract was "fine", and she distrusted that. She was right: the diagnosis found thirteen kinds of problem, from diagnosis codes written two ways (which silently changes the top-10 list in question 2) to encounters discharged before they were admitted (which the as-is readmission rate counted as their own readmission).

But the diagnosis is a snapshot of one extract. The clinical system keeps taking data from several source systems every day. Without something watching, the next problem arrives the way these did: unnoticed, until a figure in a leadership meeting is wrong and nobody can say why. With the readmission penalty starting next fiscal year, a wrong readmission rate costs money.

## What it does

Every night, as part of the refresh, it re-runs eleven checks taken from the diagnosis and stores the results. One view, `reporting.data_quality_latest`, shows each check tonight against last night, with a status:

| Status | Means |
|---|---|
| **new problem** | none last night, some tonight: something changed in a source system |
| **worse** | more than last night |
| **better** | fewer than last night: a fix upstream is working |
| **unchanged** | same as last night |
| **clear** | none, then or now |

Each check says what it looks for, which of the four questions it threatens, and which finding in `docs/data-diagnosis.md` it comes from (`reporting.data_quality_check`), so anyone on the team can read why it exists without asking whoever wrote it.

The eleven checks and tonight's figures on the sample:

| Check | Looks for | Sample |
|---|---|---|
| DQ01 | Diagnosis codes written more than one way | 17 codes |
| DQ02 | Encounters whose specialty differs from their provider's | 1,397 (1.01%) |
| DQ03 | Encounters with no specialty of their own | 0, clear |
| DQ04 | Encounters whose patient isn't in the register | 95 (0.07%) |
| DQ05 | Encounters whose provider doesn't exist | 240 (0.17%) |
| DQ06 | Bills whose encounter doesn't exist | 311 (0.23%) |
| DQ07 | Encounters with more than one primary diagnosis | 1,515 (1.09%) |
| DQ08 | Encounters discharged before they were admitted | 180 (0.13%) |
| DQ09 | Encounters since the July 2025 upgrade with no department | 0, clear |
| DQ10 | Patients sharing a name and date of birth with another | 925 patients in 462 groups (2.28%) |
| DQ11 | Visit types other than the three expected | 0, clear |

The clear checks matter as much as the others: DQ09 going from clear to "new problem" would mean the department recording broke, and the provider history (ADR-004) would start losing data again.

## What it's worth to Efua and her team

- **She hears about bad data before leadership does.** One query each morning, or one dashboard tile, instead of discovering it in a meeting.
- **It answers "can I trust this number?"** When someone asks about a figure, the team can show which checks were clear the night it was computed.
- **It shows whether fixes work.** If a source system is corrected, the count goes "better", with dates, which is evidence to take back to the team that owns that system.
- **It isn't a black box.** It's eleven plain counts in one file, each with its reason written next to it. Adding a check is one row in `data_quality_check` and one query in `09_record_data_quality.sql`. This matters after the contractor's unreadable stored procedures.

## How to use it

```sql
-- this morning's picture
SELECT check_code, description, problem_rows, problem_pct, previous_problem_rows, status
FROM reporting.data_quality_latest;

-- one check over time
SELECT l.finished_at::date AS night, r.problem_rows
FROM reporting.data_quality_result AS r
JOIN reporting.refresh_log AS l USING (refresh_id)
WHERE r.check_code = 'DQ04'
ORDER BY night;
```

`refresh.sql` also prints the view at the end of every run.

## Evidence

- `tests.sql` D1: every check is recorded on every refresh.
- `tests.sql` D2: the watch's figures equal the diagnosis's own queries (311 bills with no encounter, 95 encounters with a missing patient).
- `tests.sql` R2: a second refresh on unchanged data shows every check as unchanged or clear.
- The statuses were checked by recording a made-up night with one new problem, one worse and one better count, inside a transaction that was then rolled back: the view showed "new problem", "worse" and "better" as expected.
- Cost: about 27 seconds added to the refresh at factor 12 on a test machine; most checks count tables the refresh has just built.

## What it doesn't do

- It doesn't fix anything: it counts and compares. Fixing belongs upstream, in the systems that send the data.
- It doesn't alert anyone by itself. The next step would be an email or Slack message when any status is "new problem" or "worse", from the same job that runs the refresh.
- DQ10 (same name and date of birth) flags possible duplicates, not proven ones: two different people can share both. On the scaled copies it is inflated by design, because `scale_up.py` repeats the sample's names and birth dates under new ids; read DQ10 on the sample or on real data only.
