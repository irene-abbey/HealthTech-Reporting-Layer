-- 03_time_as_is.sql
-- Times the four questions in 01_as_is_questions.sql against the clinical
--   schema: one cold pass (straight after a restart) and five warm passes.
-- Every question, 3a included, runs in all six passes, so each has one cold
--   time and a median of five warm times. 3a is stopped at 60 seconds.
-- Output is discarded (\o /dev/null), so only the timings are kept.
-- Run through scripts/run_diagnosis.ps1, which restarts the database first and
--   runs this from a copy inside the container: reading the same file over and
--   over through the Windows folder mount fails partway ("could not read from
--   input file: No data available").

\timing on
\o /dev/null
SET statement_timeout = '60s';

\echo pass 1 (cold)
\ir 01_as_is_questions.sql

\echo pass 2 (warm)
\ir 01_as_is_questions.sql
\echo pass 3 (warm)
\ir 01_as_is_questions.sql
\echo pass 4 (warm)
\ir 01_as_is_questions.sql
\echo pass 5 (warm)
\ir 01_as_is_questions.sql
\echo pass 6 (warm)
\ir 01_as_is_questions.sql
