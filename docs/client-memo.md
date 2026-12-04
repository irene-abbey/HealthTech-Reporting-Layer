# Memo to Dr Efua Mensah: the new reporting layer

**From:** Irene Abbey · **Date:** 4 December 2026 · **Subject:** Your four leadership questions, answered in under a second, without touching the clinical system

## What you have now

A separate reporting copy of the clinical data, rebuilt automatically every night at 2 am. Leadership's four questions now come from that copy, never from the clinical system, so the DBA no longer needs to block analysts during the day.

| Your success criterion | Result |
|---|---|
| Answers fast enough to pull up mid-meeting | Each of the four questions answers in about **one thousandth of a second**. Today, against the clinical system, they take 1 to 14 seconds, and the readmission rate doesn't finish at all. |
| Still fast as the network grows | Same speed on three times today's volume. The nightly rebuild takes about 1½ minutes today and about 5 minutes at three times the volume. |
| Clinical system never touched | It is only read, once a night, for those few minutes. Nothing in it was changed. |
| Refreshed on a documented schedule, not a black box | Every night at 2 am. Each run is logged. The design is one diagram, with a short written reason for each decision. Automatic checks confirm every visit, bill and amount matches the clinical system to the cent. |
| Provider department history | Recorded from now on. Reports about the past show where a provider was at the time. |

## What I found that you should know

1. **The readmission rate depends on its definition, and the gap is large.** As worded (any return visit within 30 days), every specialty sits at about **24%**. Counting only hospital stays followed by another stay, as readmission penalties usually do, gives **7.9%**. Planned follow-up appointments make up most of the difference. Both figures are available. Before the penalty year starts, the definition needs a decision.
2. **The list of common conditions and treatments was wrong.** Some diagnosis codes are entered two ways (with and without a dot), which split them in two. After merging them, 5 of the top 10 combinations change. The new layer merges them.
3. **About 1% of visits disagree on their specialty**, depending on which field is read. The layer uses the specialty recorded on the visit, consistently.
4. **Provider department history before July 2025 is partly lost.** It was never recorded. From July 2025 it is recovered from visit records with high confidence. Before that, each provider is assumed to have been where they were first recorded, which is likely wrong for about **6 to 7%** of visits in reports by department for those months.
5. **Some patient records contradict themselves.** 738 patients recorded as having died came back within 30 days; thousands of childbirth and female breast cancer records belong to patients recorded as male; and about 2% of patients may be recorded twice under different ids. The data can't show which field is wrong, so nothing was changed: these need checking in the source systems, and reports by sex or age shouldn't be trusted until they are.

## Recommendations

1. **Decide the readmission definition** with the clinical leads: in particular, whether planned follow-ups, planned returns and hospital transfers count. The data records each, so the layer can apply the decision straight away.
2. **Ask the source systems' owners to fix how diagnosis codes and patient records are entered**, so these problems stop at the source.
3. **Recover pre-July 2025 department history** from HR transfer records or old backups, if they exist. The layer can take them in.
4. **On the team's proposals:** don't add indexes to the clinical system and don't move to MongoDB. The reporting copy solves the speed problem without either (details in the written notes).

## Something extra: a morning data-quality check

Every night the rebuild also re-runs eleven checks on the data, and flags anything new or worse than the night before, such as a new code spelling or a jump in unknown patients. Your team sees a problem the morning after it appears, not in a leadership meeting.

## What I couldn't verify

- **Speeds on your real servers.** I measured on one laptop running the server set-up I was given. Production will differ, but the margin is large (a thousandth of a second against a one-second target).
- **Whether the possible duplicate patients are really the same people.** That needs someone with access to the full records.
- **Which same-day returns are transfers** rather than readmissions. The data doesn't say.
- **Whether "revenue" means amounts charged or amounts paid.** Both are shown. Please confirm which leadership wants.
