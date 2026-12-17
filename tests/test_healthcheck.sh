#!/usr/bin/env bash
# Tests for scripts/healthcheck.sh. Run on Linux: ./tests/test_healthcheck.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
failures=0

# A fake app: one healthy answer and one unhealthy answer
echo '{"status":"ok"}' >"$WORK/healthy"
echo '{"status":"broken"}' >"$WORK/unhealthy"
python3 -m http.server 8099 --bind 127.0.0.1 --directory "$WORK" &>/dev/null &
server=$!
trap 'kill $server; rm -r "$WORK"' EXIT
curl -s --retry 10 --retry-connrefused --retry-delay 1 -o /dev/null http://127.0.0.1:8099/

# run_check NAME=value...: run the script with these settings, save the result
run_check() {
    rm -f "$WORK/health.log"
    output="$(env HEALTH_URL=http://127.0.0.1:8099/healthy LOG_FILE="$WORK/health.log" \
        DISK_WARN=100 MEM_WARN=100 CPU_WARN=100 "$@" \
        bash "$ROOT/scripts/healthcheck.sh" 2>&1)"
    code=$?
}

expect() { # expect "description" EXIT_CODE "text that must appear"
    if [[ $code -eq $2 && $output == *"$3"* ]]; then
        echo "PASS: $1"
    else
        echo "FAIL: $1 (exit $code, expected $2)"
        echo "$output"
        failures=$((failures + 1))
    fi
}

run_check
expect "healthy server gives exit 0" 0 "OK    app"
if grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}[+-][0-9:]{5} OK +disk' "$WORK/health.log"; then
    echo "PASS: log lines have a timestamp"
else
    echo "FAIL: log lines have a timestamp"
    failures=$((failures + 1))
fi

run_check DISK_WARN=0
expect "disk above its limit gives a warning" 1 "WARN  disk"
run_check MEM_WARN=0
expect "memory above its limit gives a warning" 1 "WARN  memory"
timeout 5 bash -c 'while :; do :; done' &
run_check CPU_WARN=0
expect "CPU above its limit gives a warning" 1 "WARN  cpu"
run_check HEALTH_URL=http://127.0.0.1:8098/health
expect "app not running gives a warning" 1 "WARN  app"
run_check HEALTH_URL=http://127.0.0.1:8099/missing
expect "app error page gives a warning" 1 "WARN  app"
run_check HEALTH_URL=http://127.0.0.1:8099/unhealthy
expect "app reporting a problem gives a warning" 1 "WARN  app"
run_check DISK_WARN=lots
expect "a limit that is not a number is rejected" 2 "DISK_WARN"
run_check LOG_FILE=/no/such/folder/health.log
expect "a log file that cannot be written is rejected" 2 "Cannot write"

echo "$failures test(s) failed"
[[ $failures -eq 0 ]]
