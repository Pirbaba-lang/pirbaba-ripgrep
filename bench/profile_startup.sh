#!/bin/sh
# profile_startup.sh -- Step 17 startup/spawn profile (report-only).
# Map: --version (process startup), --files small corpus (walk),
# needle small -j1 vs auto (spawn + per-worker setup), needle
# empty dir (startup+walk floor). Proti case RUNS bar, median ms.
# Usage: PRG=./pirbaba-ripgrep sh bench/profile_startup.sh CORPUS
set -u
PRG=${PRG:-./pirbaba-ripgrep}
CORPUS=${1:-/tmp/bench-corpus}
RUNS=${RUNS:-15}
empty=$(mktemp -d)
trap 'rm -rf "$empty"' EXIT

time_case() {
    _label=$1; shift
    "$@" >/dev/null 2>&1
    _times=""
    _i=0
    while [ "$_i" -lt "$RUNS" ]; do
        _s=$(date +%s%N)
        "$@" >/dev/null 2>&1
        _e=$(date +%s%N)
        _times="$_times $(( (_e - _s) / 1000000 ))"
        _i=$((_i + 1))
    done
    _med=$(printf '%s\n' $_times | sort -n | awk -v n="$RUNS" 'NR == int((n + 1) / 2) { print }')
    echo "startup_profile $_label median_ms=$_med runs:$RUNS times:$_times"
}

time_case version "$PRG" --version
time_case files_small "$PRG" --files "$CORPUS"
time_case needle_small_j1 "$PRG" -j 1 needle "$CORPUS"
time_case needle_small_auto "$PRG" needle "$CORPUS"
time_case needle_empty "$PRG" needle "$empty"
if command -v rg >/dev/null 2>&1; then
    time_case rg_version rg --version
    time_case rg_needle_small rg needle "$CORPUS"
fi
