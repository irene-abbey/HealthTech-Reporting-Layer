# Measurement report: the four questions, before and after the reporting layer

- **Date:** 3 December 2026
- **Server:** PostgreSQL 16 in Docker, one CPU, 1 GB of memory, default settings (`docker-compose.yml`), on the laptop the work was done on
- **Data:** `scale_up.py` at its default factor 4 (554,752 encounters, about the half million in the brief) and at three times that, factor 12 (1,664,256 encounters, next year's growth and beyond)
- **Method:** each question run once straight after a database restart (cold), then five more times (warm). The tables show the cold time and the median of the five warm times. Statements were stopped at 60 seconds. Output was discarded, so only the query is timed, not sending rows to a screen.
- **Raw output:** `evidence/01_as_is_timings_x4.txt` and `_x12.txt` (before), `evidence/03_layer_timings_x4.txt` and `_x12.txt` (after)
- **Rerun:** `scripts/run_diagnosis.ps1` (before) and `scripts/run_layer_timings.ps1` (after)

## The latency budget

The brief asks for answers "fast enough to pull up mid-meeting", and question 1 "instantly". No number is given, so this report uses **under 1 second**: about as long as someone waits for a page before they notice they are waiting. Every summary answers in under 2 milliseconds, so the conclusion doesn't depend on exactly where the line is drawn.

## Results

Warm median, with the cold run in brackets.

### At the default size (factor 4)

| Question | Clinical schema as-is | Reporting layer: summary | Reporting layer: star schema, no summary |
|---|---|---|---|
| 1. Monthly volume by specialty | 1.30 s (1.25 s) | **1.1 ms** (9.1 ms) | 1.86 s (2.00 s) |
| 2. Diagnosis and procedure pairs | 3.60 s (4.30 s) | **0.6 ms** (3.2 ms) | 3.62 s (3.88 s) |
| 3. Readmission rate by specialty | first draft: did not finish in 60 s; as a join: 0.96 s (1.08 s) | **0.4 ms** (1.2 ms) | 0.34 s (0.32 s) |
| 4. Monthly revenue by specialty | 0.84 s (1.48 s) | **0.8 ms** (2.4 ms) | 0.58 s (0.52 s) |

### At three times the default (factor 12)

| Question | Clinical schema as-is | Reporting layer: summary | Reporting layer: star schema, no summary |
|---|---|---|---|
| 1. Monthly volume by specialty | 4.80 s (5.59 s) | **1.0 ms** (3.1 ms) | 7.70 s (7.94 s) |
| 2. Diagnosis and procedure pairs | 13.58 s (16.45 s) | **0.6 ms** (0.9 ms) | 5.41 s (5.99 s) |
| 3. Readmission rate by specialty | first draft: did not finish in 60 s; as a join: 3.02 s (3.01 s) | **0.3 ms** (1.3 ms) | 0.88 s (1.11 s) |
| 4. Monthly revenue by specialty | 2.43 s (2.55 s) | **0.7 ms** (1.4 ms) | 1.61 s (1.50 s) |

The summary answers are the same as the star-schema answers (`sql/reporting/06_layer_questions.sql` runs both), and the star-schema answers reconcile with the clinical tables (`sql/reporting/tests.sql`, parts A and B).

## What the numbers show

- **Every question meets the budget from the summaries, at both sizes, with room to spare.** About a millisecond each, and no slower at factor 12 than at factor 4: a summary holds a few hundred rows however many encounters are behind it. This is the design holding at next year's growth and beyond.
- **The readmission rate goes from "doesn't finish" to instant.** Written the way an analyst first writes it, against the clinical tables, it doesn't finish in a minute at either size. The layer works it out once per night, on each encounter, so asking for it costs nothing.
- **Without the summaries, the star schema alone would not meet the budget**, and for question 1 it is slower than the clinical tables (7.7 s against 4.8 s at factor 12). Counting distinct patients for each specialty, month and visit type means sorting 1.7 million rows, and with the server's default memory per query (4 MB) the sort spills to disk. The clinical query does the same sort over a narrower table. This is why the four answers are pre-computed (ADR-003) rather than left to the star schema: the shape of the data alone is not what makes them fast on this server.
- **A question nobody pre-computed still answers in 1 to 8 seconds** from the star schema at factor 12, without touching the clinical database at all: slower than a summary, but fine for an analyst's ad hoc question, and never a load on bedside systems.
- **Cold and warm are close for the summaries** (a few milliseconds either way). Cold means straight after a database restart; the operating system's file cache isn't cleared by a restart, so cold times are a best case.

## The cost: the nightly refresh

The speed is paid for once a night, when `sql/reporting/refresh.sql` rebuilds the layer. Measured on the same server, from `reporting.refresh_log`:

| Data | First refresh (builds dim_provider's history) | Second refresh (unchanged data) |
|---|---|---|
| Sample (138,688 encounters) | 26 s | 27 s |
| Factor 4 (554,752 encounters) | 1 min 28 s | 1 min 29 s |
| Factor 12 (1,664,256 encounters) | 4 min 45 s | 5 min 8 s |

- Refresh time grows roughly in step with the data: three times the encounters take about 3.3 times as long. At 20% growth a year, factor 12 is several years away.
- The refresh is the only time the clinical tables are read: about five minutes a night at next year's size, at 02:00, against reports that today read the clinical database every time anyone asks.
- Both runs gave the same row counts (`tests.sql`, test R1), so running the refresh twice is safe.
- These runs were before the data-quality watch was added (`docs/improvement.md`). It adds about 27 seconds at factor 12 on a test machine, roughly 10% of the refresh.

## Tested and not kept

- **Indexes on the clinical tables:** not tested, and not allowed: the clinical database is never touched. Part of the team proposed this; the measurements above show the summaries make it unnecessary for the four questions, and an index on the clinical tables would slow every insert the bedside systems make.
- **More memory per query (`work_mem`):** would likely speed up question 1 from the star schema by keeping its sort in memory. Not changed: the server runs on default settings, the summaries already meet the budget, and memory given to reports on a shared 1 GB server is memory taken from the clinical system.

## What wasn't measured

- **The production server.** Every figure is from one laptop running the brief's server definition. A production server will differ, likely faster; the margins (a millisecond against a one-second budget) leave plenty of room.
- **Many people at once.** Each question was timed alone. A summary is a small read, so several people asking at once in a meeting should not be noticeable, but that wasn't tested.
