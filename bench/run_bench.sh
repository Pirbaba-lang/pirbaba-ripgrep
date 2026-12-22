#!/bin/sh
# run_bench.sh -- honest timing: reference ripgrep (rg) vs pirbaba-ripgrep ($PRG)
#
# Usage:
#   bench/run_bench.sh [CORPUS] [PATTERN]
#   PRG=./pirbaba-ripgrep CORPUS=bench/corpus PATTERN=TODO RUNS=5 bench/run_bench.sh
#
# Env:
#   PRG      pirbaba-ripgrep binary      (default: ./pirbaba-ripgrep)
#   CORPUS   file or directory to search (default: bench/corpus if present,
#                                          else corpus if present, else .)
#   PATTERN  search pattern              (default: TODO)
#   RUNS     timed repetitions per tool  (default: 5; plus 1 warmup each)
#   PRG_ARGS extra args for $PRG, word-split (default: empty = prg default,
#            Step 10 auto-parallel; set PRG_ARGS="-j 1" for single baseline)
#   RG_ARGS  extra args for rg, word-split  (default: empty = rg default)
#
# Output: average wall-clock ms per run for each tool and the ratio
#   ratio = prg_ms / rg_ms   (> 1.00 means $PRG is slower, < 1.00 faster)
# If rg is not installed this prints SKIP and exits 0 -- a missing
# reference is not a failure. No numbers are invented: both sides are
# measured the same way, same pattern, same corpus, output discarded.
# Exit status 1 from a search (no matches) is normal and not an error.

set -u

PRG=${PRG:-./pirbaba-ripgrep}
PATTERN=${2:-${PATTERN:-TODO}}
RUNS=${RUNS:-5}
PRG_ARGS=${PRG_ARGS:-}
RG_ARGS=${RG_ARGS:-}

if [ $# -ge 1 ] && [ -n "$1" ]; then
    CORPUS=$1
elif [ -n "${CORPUS:-}" ]; then
    CORPUS=$CORPUS
elif [ -d bench/corpus ]; then
    CORPUS=bench/corpus
elif [ -d corpus ]; then
    CORPUS=corpus
else
    CORPUS=.
fi

case $RUNS in
    ''|*[!0-9]*|0)
        echo "run_bench: RUNS must be a positive integer (got: $RUNS)" >&2
        exit 2
        ;;
esac

# --- reference tool: missing rg is a SKIP, never a failure ------------------
if ! command -v rg >/dev/null 2>&1; then
    echo "SKIP: reference rg not found in PATH; nothing to compare against."
    echo "      (install ripgrep, or just run $PRG directly -- this is not a failure)"
    exit 0
fi

if [ ! -x "$PRG" ]; then
    echo "SKIP: PRG binary not found or not executable: $PRG" >&2
    echo "      build it first, or point PRG at the binary: PRG=/path/to/prg $0" >&2
    exit 0
fi

if [ ! -e "$CORPUS" ]; then
    echo "run_bench: corpus does not exist: $CORPUS" >&2
    exit 2
fi

# --- timing helpers ----------------------------------------------------------
# now_ms: wall clock in milliseconds. Uses GNU date nanoseconds when
# available; falls back to whole seconds (coarse, but honest) otherwise.
now_ms() {
    _ns=$(date +%s%N 2>/dev/null)
    case $_ns in
        ''|*[!0-9]*)
            _s=$(date +%s 2>/dev/null || echo 0)
            echo $((_s * 1000))
            ;;
        *)
            echo $((_ns / 1000000))
            ;;
    esac
}

# time_tool <label> <command...>
# Sets: avg_ms (integer average over $RUNS), last_status.
# One warmup run first (untimed) so caches are equally warm for both tools.
avg_ms=0
med_ms=0
min_ms=0
max_ms=0
last_status=0
time_tool() {
    _label=$1
    shift

    # Warmup (output discarded; exit 1 = no matches, still fine).
    "$@" >/dev/null 2>&1
    last_status=$?

    _total=0
    _i=0
    _times=""
    while [ "$_i" -lt "$RUNS" ]; do
        _start=$(now_ms)
        "$@" >/dev/null 2>&1
        last_status=$?
        _end=$(now_ms)
        _elapsed=$((_end - _start))
        [ "$_elapsed" -lt 0 ] && _elapsed=0
        _total=$((_total + _elapsed))
        _times="$_times $_elapsed"
        _i=$((_i + 1))
    done
    avg_ms=$((_total / RUNS))
    # Step 9: median/min/max-o report -- chhoto ms-e avg ratio
    # noise hote pare (no-match floor), variance dekha dorkar.
    _sorted=$(printf '%s\n' $_times | sort -n)
    min_ms=$(printf '%s\n' "$_sorted" | head -n 1)
    max_ms=$(printf '%s\n' "$_sorted" | tail -n 1)
    med_ms=$(printf '%s\n' "$_sorted" | awk -v n="$RUNS" 'NR == int((n + 1) / 2) { print }')
    echo "  $_label: ${avg_ms} ms/run avg, ${med_ms} ms median, min ${min_ms}, max ${max_ms}  (total ${_total} ms over ${RUNS} runs, last exit ${last_status})"
}

# --- run both, identically ---------------------------------------------------
echo "bench: pattern='$PATTERN' corpus='$CORPUS' runs=$RUNS (+1 warmup each)"
echo "bench: rg=$(command -v rg)  PRG=$PRG"
echo "bench: cores=$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo unknown) RG_ARGS='$RG_ARGS' PRG_ARGS='$PRG_ARGS'"

# Plain "pattern corpus" invocation for both, plus optional per-tool args
# (Step 10: empty args = each tool's default, i.e. auto-parallel both sides;
# PRG_ARGS="-j 1" gives the single-thread baseline). Args are word-split
# on purpose -- they are simple flags, never quoted strings.
# shellcheck disable=SC2086
time_tool "rg " rg $RG_ARGS "$PATTERN" "$CORPUS"
rg_ms=$avg_ms
rg_med=$med_ms
rg_status=$last_status

# shellcheck disable=SC2086
time_tool "prg" "$PRG" $PRG_ARGS "$PATTERN" "$CORPUS"
prg_ms=$avg_ms
prg_med=$med_ms
prg_status=$last_status

# --- report ------------------------------------------------------------------
echo "rg:  ${rg_ms} ms"
echo "prg: ${prg_ms} ms"

if [ "$rg_ms" -le 0 ] || [ "$prg_ms" -le 0 ]; then
    # Sub-millisecond / coarse-clock runs: a ratio would be noise, say so.
    echo "ratio: n/a (a run measured 0 ms -- corpus too small or clock too coarse; use a bigger corpus or more RUNS)"
else
    awk -v prg="$prg_ms" -v rg="$rg_ms" 'BEGIN {
        ratio = prg / rg
        printf "ratio: %.2fx (prg/rg avg; >1.00 prg slower, <1.00 prg faster)\n", ratio
    }'
    if [ "$rg_med" -gt 0 ] && [ "$prg_med" -gt 0 ]; then
        awk -v prg="$prg_med" -v rg="$rg_med" 'BEGIN {
            printf "ratio-median: %.2fx (prg %d ms / rg %d ms median)\n", prg / rg, prg, rg
        }'
    fi
fi

# Exit statuses above 1 mean a real error in that tool; surface it without
# hiding the timings already printed. (1 = no matches, perfectly normal.)
if [ "$rg_status" -gt 1 ] || [ "$prg_status" -gt 1 ]; then
    echo "run_bench: warning: a tool exited >1 (rg=$rg_status prg=$prg_status); timings may not be comparable" >&2
fi

exit 0
