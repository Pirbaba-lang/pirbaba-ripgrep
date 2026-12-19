#!/bin/sh
# bench_literal.sh -- literal (-F / fixed-strings) search benchmark.
#
# Times pirbaba-ripgrep doing a fixed-string search for a needle, in the
# shared run_bench style: warmup runs first (untimed), then RUNS timed
# runs, reporting min and mean wall-clock milliseconds plus the match
# count from one verification run. Two cases are measured:
#
#   1. sparse match  -- needle occurs rarely, most lines are rejected
#   2. absent needle -- no match at all, forces a full scan (exit 1)
#
# If a reference `rg` is available it is timed on the same cases for
# comparison. Timings are informational only, never a pass/fail gate;
# the script fails only if a search returns an unexpected exit code
# (0 = match, 1 = no match, 2+ = error).
#
# Usage:
#   bench/bench_literal.sh [needle] [target]
#
#   needle   literal string to search for        (default: needle)
#   target   file or directory to search         (default: generated
#            haystack, needle planted every 1000 lines; when a target
#            is given the needle should occur in it)
#
# Env:
#   PRG      path to pirbaba-ripgrep binary      (default: ./pirbaba-ripgrep)
#   RG       reference ripgrep binary, or "none" (default: rg)
#   RUNS     timed runs per case                 (default: 10)
#   WARMUP   untimed warmup runs per case        (default: 2)
#   LINES    lines in the generated haystack     (default: 200000)
#   NEEDLE   needle, if not given as an argument (default: needle)
#
# Run from the repo root, same convention as tests/cases/*.sh.

set -u

PRG=${PRG:-./pirbaba-ripgrep}
RG=${RG:-rg}
RUNS=${RUNS:-10}
WARMUP=${WARMUP:-2}
LINES=${LINES:-200000}
NEEDLE=${NEEDLE:-needle}
TARGET=""
BENCH_FAIL=0

usage() {
    echo "usage: bench/bench_literal.sh [needle] [target]"
    echo "env: PRG RG RUNS WARMUP LINES NEEDLE (see header comment)"
}

while [ $# -gt 0 ]; do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --) shift; break ;;
        -*) echo "bench_literal: unknown option: $1" >&2; usage >&2; exit 2 ;;
        *) break ;;
    esac
done
if [ $# -ge 1 ]; then NEEDLE=$1; shift; fi
if [ $# -ge 1 ]; then TARGET=$1; shift; fi
if [ $# -gt 0 ]; then
    echo "bench_literal: too many arguments" >&2; usage >&2; exit 2
fi

# Numeric env knobs must be plain non-negative integers.
for _v in "$RUNS" "$WARMUP" "$LINES"; do
    case $_v in
        ''|*[!0-9]*)
            echo "bench_literal: RUNS/WARMUP/LINES must be integers" >&2
            exit 2 ;;
    esac
done
if [ "$RUNS" -lt 1 ] || [ "$LINES" -lt 1 ]; then
    echo "bench_literal: RUNS and LINES must be >= 1" >&2
    exit 2
fi

if [ ! -x "$PRG" ]; then
    echo "bench_literal: PRG is not executable: $PRG" >&2
    echo "bench_literal: build first, or set PRG=/path/to/pirbaba-ripgrep" >&2
    exit 2
fi

TMP=$(mktemp -d) || { echo "bench_literal: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT INT TERM

# Default target: generated haystack, needle planted every 1000 lines,
# so the sparse case has a known small match count and the absent case
# still scans every line. Filler text must not contain the needle.
GENERATED=0
if [ -z "$TARGET" ]; then
    TARGET="$TMP/haystack.txt"
    GENERATED=1
    awk -v n="$LINES" -v needle="$NEEDLE" 'BEGIN {
        for (i = 1; i <= n; i++) {
            if (i % 1000 == 0)
                printf "line%06d %s in a haystack of ordinary words\n", i, needle
            else
                printf "line%06d the quick brown fox jumps over the lazy dog %d\n", i, i
        }
    }' >"$TARGET" || { echo "bench_literal: haystack generation failed" >&2; exit 2; }
elif [ ! -e "$TARGET" ]; then
    echo "bench_literal: target does not exist: $TARGET" >&2
    exit 2
fi

ABSENT="zzz_absent_needle_zzz"
if [ "$ABSENT" = "$NEEDLE" ]; then ABSENT="${ABSENT}_x"; fi

# now_ns -- nanosecond wall clock; falls back to whole seconds where
# `date +%N` is unsupported (prints a literal N).
now_ns() {
    _t=$(date +%s%N)
    case $_t in
        *N) echo $(( $(date +%s) * 1000000000 )) ;;
        *)  echo "$_t" ;;
    esac
}

# run_bench <label> <want-exit: 0|1|any> <cmd...>
# One verification run (exit code checked, matches counted), WARMUP
# untimed runs, then RUNS timed runs with stdout discarded.
run_bench() {
    _label=$1; _want=$2; shift 2

    "$@" >"$TMP/out" 2>"$TMP/err"
    _code=$?
    _matches=$(wc -l <"$TMP/out" | tr -d ' ')
    _ok=1
    if [ "$_code" -ge 2 ]; then _ok=0; fi
    if [ "$_want" != "any" ] && [ "$_code" -ne "$_want" ]; then _ok=0; fi
    if [ "$_ok" -eq 0 ]; then
        echo "FAIL $_label (exit $_code, want $_want)"
        sed 's/^/    /' "$TMP/err" >&2
        BENCH_FAIL=1
        return
    fi

    _i=0
    while [ "$_i" -lt "$WARMUP" ]; do
        "$@" >/dev/null 2>&1
        _i=$(( _i + 1 ))
    done

    _total=0
    _min=""
    _i=0
    while [ "$_i" -lt "$RUNS" ]; do
        _start=$(now_ns)
        "$@" >/dev/null 2>&1
        _end=$(now_ns)
        _elapsed=$(( _end - _start ))
        if [ "$_elapsed" -lt 0 ]; then _elapsed=0; fi
        _total=$(( _total + _elapsed ))
        if [ -z "$_min" ] || [ "$_elapsed" -lt "$_min" ]; then
            _min=$_elapsed
        fi
        _i=$(( _i + 1 ))
    done

    _min_ms=$(awk -v ns="$_min" 'BEGIN { printf "%.3f", ns / 1000000 }')
    _mean_ms=$(awk -v ns="$_total" -v r="$RUNS" \
        'BEGIN { printf "%.3f", ns / r / 1000000 }')
    printf '%-32s runs=%s min=%s ms mean=%s ms matches=%s\n' \
        "$_label" "$RUNS" "$_min_ms" "$_mean_ms" "$_matches"
}

echo "bench_literal: -F fixed-string search"
echo "  prg:    $PRG"
echo "  needle: $NEEDLE"
if [ "$GENERATED" -eq 1 ]; then
    echo "  target: generated haystack ($LINES lines, needle every 1000)"
else
    echo "  target: $TARGET"
fi
echo "  runs:   $RUNS timed + $WARMUP warmup per case"

# With a generated haystack the needle is known to occur; with a
# user-supplied target accept match or no-match for the needle case.
if [ "$GENERATED" -eq 1 ]; then _needle_want=0; else _needle_want=any; fi

run_bench "prg -F needle (sparse)"  "$_needle_want" "$PRG" -F "$NEEDLE" "$TARGET"
run_bench "prg -F absent (full scan)" 1             "$PRG" -F "$ABSENT" "$TARGET"

# Reference ripgrep on the identical cases, when available.
if [ "$RG" != "none" ] && command -v "$RG" >/dev/null 2>&1; then
    run_bench "rg -F needle (reference)"  "$_needle_want" "$RG" -F "$NEEDLE" "$TARGET"
    run_bench "rg -F absent (reference)"  1               "$RG" -F "$ABSENT" "$TARGET"
else
    echo "  (reference rg not available or RG=none; skipped)"
fi

if [ "$BENCH_FAIL" -ne 0 ]; then
    echo "bench_literal: FAIL (unexpected exit code above)"
    exit 1
fi
echo "bench_literal: done"
exit 0
