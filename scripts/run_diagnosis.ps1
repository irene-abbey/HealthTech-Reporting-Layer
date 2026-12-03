# run_diagnosis.ps1
# Runs the whole data diagnosis in one command, from the repository folder:
#   1. the integrity checks on the sample        -> evidence/02_integrity_checks.txt
#   2. the four as-is questions on the sample    -> evidence/01_as_is_results_sample.txt
#   3. the timings at factor 4 and factor 12     -> evidence/01_as_is_timings_x4.txt, _x12.txt
# Needs: docker compose up -d, and the three databases loaded (see README).
# Every psql run happens inside the container (sh -c), so its output is written
#   as plain UTF-8 by Linux, not re-encoded by PowerShell, and from a copy of
#   sql/ in /tmp (see 03_time_as_is.sql for why).
# Takes about 20 minutes: question 3a waits up to 60 seconds in every pass.

$ErrorActionPreference = "Stop"

function Invoke-InContainer($command) {
    docker compose exec -T db sh -c "rm -rf /tmp/sql && cp -r /lab/sql /tmp/sql && $command"
}

function Restart-Database {
    docker compose restart db | Out-Null
    do { Start-Sleep -Seconds 2 } until ((docker inspect -f '{{.State.Health.Status}}' healthtech) -eq "healthy")
}

Write-Host "1/4 integrity checks on the sample"
Invoke-InContainer "psql -U healthtech -d healthtech -f /tmp/sql/diagnosis/02_integrity_checks.sql > /lab/evidence/02_integrity_checks.txt 2>&1"

Write-Host "2/4 as-is questions on the sample (results kept)"
Invoke-InContainer "psql -U healthtech -d healthtech -v skip_q3a=true -f /tmp/sql/diagnosis/01_as_is_questions.sql > /lab/evidence/01_as_is_results_sample.txt 2>&1"

foreach ($factor in 4, 12) {
    Write-Host "timings at factor $factor (restart first, so pass 1 is cold)"
    Restart-Database
    Invoke-InContainer "psql -U healthtech -d healthtech_x$factor -f /tmp/sql/diagnosis/03_time_as_is.sql > /lab/evidence/01_as_is_timings_x$factor.txt 2>&1"
}

Write-Host "Done. Check: each timings file has 37 'Time:' lines and no 'could not read'."
