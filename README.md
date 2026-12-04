# HealthTech reporting layer

A reporting layer for HealthTech Analytics' clinical data, on PostgreSQL. Dr Efua Mensah's four leadership questions (specialty volumes, diagnosis and procedure pairs, readmission rates, revenue) answer in about a millisecond from a separate `reporting` schema, rebuilt every night, without ever writing to the clinical tables.

**Start here:** the one-page summary for Dr Mensah, [`docs/client-memo.md`](docs/client-memo.md).

## What's where

| Path | What it is |
|---|---|
| `M04_Resources/` | The extract as supplied: `schema.sql`, `load.sql`, and the sample CSVs in `data/`. Unchanged. |
| `docker-compose.yml`, `.env.example` | PostgreSQL 16 on the brief's server: one CPU, 1 GB of memory, default settings, on port 5433. The repo is mounted inside the container at `/lab`. |
| `scale_up.py` | Grows the sample (`--factor 4` is the default; 12 is three times that). As supplied. |
| `sql/diagnosis/` | Part 1: the four questions against the clinical schema as-is (`01`), the integrity checks (`02`), and the timing passes (`03`). |
| `sql/reporting/` | Parts 2 and 3: the reporting layer. `run_all.sql` builds and fills it; `refresh.sql` is the nightly refresh; `tests.sql` checks it. |
| `scripts/` | One-command runs from Windows PowerShell: the diagnosis and its timings, and the layer's timings. |
| `evidence/` | Raw output of every load, check and timing run quoted in the docs. |
| `docs/data-diagnosis.md` | Findings, ranked by risk, with the as-is timings and the holes in the readmission definition. |
| `docs/decisions/` | ADR-001 grain · ADR-002 diagnosis-procedure bridge · ADR-003 what is pre-computed · ADR-004 provider department history and how much is recoverable |
| `docs/diagrams/` | ERDs of the clinical source and the reporting layer (Mermaid, renders on GitHub, plus PNGs). |
| `docs/measurement-report.md` | Timings before and after, at the default size and at 3×, and the refresh's cost. |
| `docs/nosql-memo.md` | Which workloads would suit a document or key-value store, and why the rest stays relational; the view on indexing the clinical database. |
| `docs/improvement.md` | The improvement beyond the brief: the nightly data-quality watch. |
| `docs/working-notes.md` | Notes kept while working. |

Not in the repository (see `.gitignore`): `.env` (your password), the CSVs, and `scaled/`.

## Run it from a fresh clone

Needs Docker and Python 3. Commands are for Windows PowerShell, from the repository folder; on Mac or Linux they are the same apart from the `.ps1` scripts.

**1. Server.** Copy `.env.example` to `.env`, set a password, then:
```powershell
docker compose up -d
```

**2. Data.** Put the extract's CSVs in `M04_Resources/data/` (they aren't committed). Make the scaled copies:
```powershell
python scale_up.py --factor 4
python scale_up.py --factor 12
```

**3. Load the clinical schema** into three databases: the sample, factor 4 and factor 12. `load.sql` reads `data/*.csv` from the folder it runs in, so each load runs in its own folder:
```powershell
docker compose exec -w /lab/M04_Resources db psql -U healthtech -d healthtech -f schema.sql -f load.sql
docker compose exec db createdb -U healthtech healthtech_x4
docker compose exec -w /lab/scaled/x4 db psql -U healthtech -d healthtech_x4 -f /lab/M04_Resources/schema.sql -f /lab/M04_Resources/load.sql
docker compose exec db createdb -U healthtech healthtech_x12
docker compose exec -w /lab/scaled/x12 db psql -U healthtech -d healthtech_x12 -f /lab/M04_Resources/schema.sql -f /lab/M04_Resources/load.sql
```
Row counts to expect: `evidence/00_load_sample.txt`, `_x4.txt`, `_x12.txt`.

**4. Diagnosis (Part 1):** checks, as-is answers and as-is timings, about 20 minutes:
```powershell
powershell -ExecutionPolicy Bypass -File scripts\run_diagnosis.ps1
```

**5. Build the reporting layer and test it** in each database (sample shown; repeat with `healthtech_x4` and `healthtech_x12`):
```powershell
docker compose exec -T db sh -c "rm -rf /tmp/sql && cp -r /lab/sql /tmp/sql && psql -U healthtech -d healthtech -f /tmp/sql/reporting/run_all.sql && psql -U healthtech -d healthtech -f /tmp/sql/reporting/tests.sql"
```
`-T` stops psql opening long results in a pager, which would otherwise stop the tests from running. Every line of `tests.sql` should end in **pass**: nothing lost between the clinical tables and the layer (A), answers that agree with the clinical tables (B), provider history (C), the data-quality watch (D), and a second refresh that changes nothing (R).

**6. Layer timings (Part 4):** about 2 minutes:
```powershell
powershell -ExecutionPolicy Bypass -File scripts\run_layer_timings.ps1
```

### Things that will catch you out

- **Run SQL from a copy inside the container** (`cp -r /lab/sql /tmp/sql`, as above), not straight from `/lab`. Reading the same file repeatedly through Docker's Windows folder mount fails partway with `could not read from input file: No data available`.
- **Let the container write evidence files** (`sh -c "... > /lab/evidence/..."`), not PowerShell's `>`: PowerShell adds its own error text to the file and saves it as UTF-16.
- **Run `tests.sql` and the timings in a terminal with psql**, not a GUI or the VS Code extension: they use psql commands (`\ir`, `\timing`, `\if`), and the extension times drawing the results, not the query.

## Refresh schedule

`sql/reporting/refresh.sql` rebuilds the layer from the clinical tables **every night at 02:00**, outside the hours the DBA protects. It runs as one transaction: if any step fails, nothing changes, and readers keep the previous night's figures. It takes about 1½ minutes at today's size and about 5 minutes at three times it (`docs/measurement-report.md`).

On the server, schedule it with cron (or the Windows Task Scheduler running the same command):
```
0 2 * * *  docker compose -f /path/to/repo/docker-compose.yml exec -T db sh -c "rm -rf /tmp/sql && cp -r /lab/sql /tmp/sql && psql -U healthtech -d healthtech -v ON_ERROR_STOP=1 -f /tmp/sql/reporting/refresh.sql"
```

Every run adds a row to `reporting.refresh_log` (when it ran, what it loaded), so anyone can see the layer is up to date, and a missed night shows as a gap. It can also be run by hand at any time; running it twice is safe.

## Asking the four questions

```sql
SELECT * FROM reporting.q1_monthly_volume;              -- encounters and distinct patients by specialty, month, visit type
SELECT * FROM reporting.q2_diagnosis_procedure_pairs;   -- diagnosis and procedure pairs, most common first with ORDER BY
SELECT * FROM reporting.q3_readmission_by_specialty;    -- both definitions: the brief's, and inpatient to inpatient
SELECT * FROM reporting.q4_monthly_revenue;             -- charged and paid, by specialty and billing month
SELECT * FROM reporting.data_quality_latest;            -- this morning's data-quality picture
```
Any other question can be asked of the star schema directly (`fact_encounter`, `fact_billing` and their dimensions; see the ERD): 1 to 8 seconds at factor 12, and still never touching the clinical tables.

## Maintenance

| When | What to do |
|---|---|
| Every morning | `SELECT * FROM reporting.data_quality_latest;` Anything **new problem** or **worse** is worth a look before it reaches a report. |
| After a missed night | Check `reporting.refresh_log`, then run `refresh.sql` by hand. |
| A new specialty, department or diagnosis code appears | Nothing: the refresh picks it up. A diagnosis code written a new way is merged automatically if it differs only in case, spaces or the dot. |
| A provider moves department | Nothing: the next refresh closes their old row in `dim_provider` and opens a new one (ADR-004). **Never rebuild `dim_provider` from scratch**: it holds history the clinical system doesn't keep. `01_schema.sql` never drops it. |
| Pre-July 2025 department history is found (HR records, backups) | Replace the `assumed` rows in `dim_provider` for those providers, then refresh. `history_source` shows which periods were corrected. |
| The readmission definition is decided | Change the two flags in `sql/reporting/04_load_facts.sql` (section 1), then refresh. |
| A new leadership question | Add a materialized view to `05_summaries.sql` and a `REFRESH` line to `refresh.sql` (ADR-003). |
| A new data-quality check | One row in `data_quality_check` (`08_data_quality.sql`) and one query in `09_record_data_quality.sql`. |
| After any change | Run `tests.sql`: every line should say pass. |

## What I couldn't verify

Production server speeds (measured on one laptop running the supplied server), whether the possible duplicate patients are really the same people, which same-day returns are transfers, provider departments before July 2025, and whether revenue means charged or paid. Details in `docs/client-memo.md` and the ADRs.
