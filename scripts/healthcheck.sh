#!/usr/bin/env bash
#
# Check disk, memory, CPU and the app's /health page.
# Each result is shown and logged with a timestamp.
#
# Settings (environment variables; see config/healthcheck.env.example):
#   HEALTH_URL, LOG_FILE, DISK_WARN, MEM_WARN, CPU_WARN
#
# Exit codes: 0 = all good, 1 = at least one warning, 2 = bad settings

set -uo pipefail # no -e: one failed check must not stop the others

HEALTH_URL="${HEALTH_URL:-http://127.0.0.1/health}"
LOG_FILE="${LOG_FILE:-/var/log/devops-webapp/health.log}"
DISK_WARN="${DISK_WARN:-80}"
MEM_WARN="${MEM_WARN:-80}"
CPU_WARN="${CPU_WARN:-90}"
warnings=0

die() { echo "ERROR: $*" >&2; exit 2; }

record() { # record LEVEL CHECK MESSAGE
    printf '%s %-5s %-6s %s\n' "$(date --iso-8601=seconds)" "$1" "$2" "$3" |
        tee -a "$LOG_FILE"
    [[ $1 == OK ]] || warnings=$((warnings + 1))
}

check_limit() { # check_limit CHECK USED_PERCENT LIMIT
    if [[ ! $2 =~ ^[0-9]+$ ]]; then
        record WARN "$1" "could not be measured"
    elif (($2 > $3)); then
        record WARN "$1" "$2% used, above the $3% limit"
    else
        record OK "$1" "$2% used (limit $3%)"
    fi
}

disk_used() { df --output=pcent / | tr -dc '0-9'; }

memory_used() {
    awk '/^MemTotal:/ {total = $2} /^MemAvailable:/ {free = $2}
         END {printf "%d", (total - free) * 100 / total}' /proc/meminfo
}

# /proc/stat counts CPU time since boot, so compare two readings 1 second apart
cpu_used() {
    { grep '^cpu ' /proc/stat; sleep 1; grep '^cpu ' /proc/stat; } |
        awk '{idle = $5 + $6; total = 0
              for (i = 2; i <= 9; i++) total += $i
              if (NR == 1) {idle1 = idle; total1 = total}}
             END {if (total > total1)
                      printf "%d", 100 - (idle - idle1) * 100 / (total - total1)}'
}

check_app() {
    local reply
    if ! reply="$(curl --fail --silent --show-error --max-time 5 "$HEALTH_URL" 2>&1)"; then
        record WARN app "$HEALTH_URL failed: $reply"
    elif [[ ! $reply =~ \"status\":\ *\"ok\" ]]; then
        record WARN app "$HEALTH_URL answered, but did not report ok"
    else
        record OK app "$HEALTH_URL responded ok"
    fi
}

for name in DISK_WARN MEM_WARN CPU_WARN; do
    [[ ${!name} =~ ^(0|[1-9][0-9]?|100)$ ]] ||
        die "$name must be a whole number from 0 to 100, got: ${!name}"
done
{ : >>"$LOG_FILE"; } 2>/dev/null || die "Cannot write to log file $LOG_FILE"

check_limit disk "$(disk_used)" "$DISK_WARN"
check_limit memory "$(memory_used)" "$MEM_WARN"
check_limit cpu "$(cpu_used)" "$CPU_WARN"
check_app

((warnings == 0)) || exit 1
