# NoSQL memo: which workloads suit a document or key-value store, and why the rest stays relational

- **Date:** 3 December 2026
- **For:** Dr Efua Mensah and the team
- **Question:** part of the team wants to move everything to MongoDB; part wants to add indexes to the clinical database. Dr Mensah asked for a professional view on both.

## In short

Don't move the clinical system or the reporting layer to MongoDB. The four leadership questions are counts and totals across patients, providers, specialties and months, joined together: exactly the work relational databases are built for, and PostgreSQL now answers all four in about a millisecond (`docs/measurement-report.md`). A document store would make those questions harder, not faster, and the brief rules out new products this year anyway. A few future workloads would suit a document or key-value shape, and PostgreSQL can serve them itself, through its JSON support, without a second product.

Don't add indexes to the clinical database either: the reporting layer removes the reason for them.

## What a document or key-value store is good at

- **A document store** (MongoDB) keeps each record as one self-contained document, nested: a patient with their visits inside, say. It is fast when you always read and write a whole document by its key, and when records vary in shape.
- **A key-value store** (Redis) keeps a value under a key and nothing else: the fastest possible "give me the thing called X", with no way to ask "give me every X where…".

Both trade away what the four questions depend on: joining one kind of record to another, and adding up across many records at once.

## Workloads that would suit one

| Workload | Why it fits | In PostgreSQL meanwhile |
|---|---|---|
| **A patient's whole history on one screen** (a clinician's summary view, or a future patient app) | Always read as one unit, by patient, never added up across patients | A `jsonb` column or a view that builds one document per patient |
| **Incoming messages from other systems kept as received** (lab results, referrals in HL7 or FHIR format) | Their shape varies by sender and version; keeping the original matters for audit | A `jsonb` table, indexed on the fields people search |
| **Caching a finished report or dashboard** for many viewers at once | Read many times by a single key, rebuilt on a schedule | The materialized views already do this |
| **Data whose fields change often** (free-text notes, device readings with sender-specific fields) | No fixed set of columns to design up front | `jsonb` |

None of these is one of the four questions, and none is needed this year. If one becomes a real need, PostgreSQL's `jsonb` type covers it on the existing server, which keeps to "no new products this year".

## Why the rest stays relational

- **The four questions are all joins and totals across many records.** Encounters by specialty and month; diagnoses paired with procedures; one encounter compared with the same patient's next; bills by specialty. In MongoDB each would be an aggregation pipeline that either repeats data across documents or rebuilds the joins by hand.
- **The many-to-many relationship has no natural home in a document.** If diagnoses and procedures sit inside the encounter document, counting "how many encounters pair diagnosis X with procedure Y across the network" means unpacking every document, the same work as the slow as-is query. ADR-002's bridges exist to avoid exactly that.
- **Money needs transactions and constraints.** Billing totals must reconcile to the cent (they do: `tests.sql`, test A3). Relational constraints and transactions make that the default.
- **Moving the data doesn't clean it.** The problems found in the diagnosis (diagnosis codes written two ways, specialty copies that disagree, encounters pointing at missing patients) would move into MongoDB unchanged, and with no schema there, nothing would stop new ones.
- **The team's skills and tools are SQL**, and the brief rules out new products this year.

## The other proposal: indexes on the clinical database

They would speed up some reports: an index on `encounters.patient_id`, for example, would make the readmission query finish. But:

- **Leadership's condition was that the clinical database is never touched.**
- **Every index slows every insert and update**, because the index has to be updated too. Those inserts are the bedside systems recording care: the work the DBA is protecting.
- **Reports would still run against the clinical database during the day**, sharing its CPU and memory with bedside systems. Faster queries still load the same server.
- **The reporting layer does the job without them:** it reads the clinical tables once a night for about five minutes at next year's size, and every report after that reads the layer.

## Recommendation

1. Keep PostgreSQL for the clinical system and the reporting layer.
2. Don't index the clinical database; send reports to the reporting layer.
3. If a whole-record workload appears (a patient summary screen, incoming FHIR messages), start with a `jsonb` table in PostgreSQL, and revisit a separate document store only if that proves not enough.
