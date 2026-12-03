-- 07_time_layer.sql
-- Times the four questions against the reporting layer, the same way the
--   as-is questions were timed (sql/diagnosis/03_time_as_is.sql): one cold
--   pass straight after a database restart, then five warm passes. Each pass
--   runs 1a, 1b, 2a, 2b, 3a, 3b, 4a, 4b in that order.
-- Output is discarded (\o /dev/null), so only the timings are kept.
-- Run through scripts/run_layer_timings.ps1, which restarts the database
--   first and runs this from a copy inside the container.

\timing on
\o /dev/null
SET statement_timeout = '60s';

\echo pass 1 (cold)
\ir 06_layer_questions.sql
\echo pass 2 (warm)
\ir 06_layer_questions.sql
\echo pass 3 (warm)
\ir 06_layer_questions.sql
\echo pass 4 (warm)
\ir 06_layer_questions.sql
\echo pass 5 (warm)
\ir 06_layer_questions.sql
\echo pass 6 (warm)
\ir 06_layer_questions.sql
