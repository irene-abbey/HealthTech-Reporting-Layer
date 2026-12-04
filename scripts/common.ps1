# common.ps1
# Helpers shared by run_diagnosis.ps1 and run_layer_timings.ps1 (dot-sourced:
#   . "$PSScriptRoot\common.ps1"), so the copy-then-run step is written once.

# Runs a shell command inside the database container, after copying sql/ to
#   /tmp/sql: reading the same file repeatedly through Docker's Windows folder
#   mount fails partway ("could not read from input file: No data available").
#   Redirections inside $command run in the container, so evidence files are
#   written as plain UTF-8, not re-encoded by PowerShell.
function Invoke-InContainer($command) {
    docker compose exec -T db sh -c "rm -rf /tmp/sql && cp -r /lab/sql /tmp/sql && $command"
}

# Restarts the database and waits until it accepts connections, so the next
#   timing pass starts cold.
function Restart-Database {
    docker compose restart db | Out-Null
    do { Start-Sleep -Seconds 2 } until ((docker inspect -f '{{.State.Health.Status}}' healthtech) -eq "healthy")
}
