# run_layer_timings.ps1
# Times the four questions against the reporting layer at factor 4 and
#   factor 12, in one command, from the repository folder:
#     evidence/03_layer_timings_x4.txt and _x12.txt
# Needs: docker compose up -d, and the reporting layer built in healthtech_x4
#   and healthtech_x12 (sql/reporting/run_all.sql).
# Restarts the database before each factor, so pass 1 is cold. Runs psql
#   inside the container from a copy of sql/ (see sql/diagnosis/03_time_as_is.sql
#   for why). Takes about 2 minutes.

$ErrorActionPreference = "Stop"

function Restart-Database {
    docker compose restart db | Out-Null
    do { Start-Sleep -Seconds 2 } until ((docker inspect -f '{{.State.Health.Status}}' healthtech) -eq "healthy")
}

foreach ($factor in 4, 12) {
    Write-Host "layer timings at factor $factor (restart first, so pass 1 is cold)"
    Restart-Database
    docker compose exec -T db sh -c "rm -rf /tmp/sql && cp -r /lab/sql /tmp/sql && psql -U healthtech -d healthtech_x$factor -f /tmp/sql/reporting/07_time_layer.sql > /lab/evidence/03_layer_timings_x$factor.txt 2>&1"
}

Write-Host "Done. Check: each file has 55 'Time:' lines (1, then 9 per pass: the SET and 8 questions) and no ERROR."
