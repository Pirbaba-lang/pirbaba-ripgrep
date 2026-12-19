#!/bin/sh
# step2_context.sh -- context (-A / -B / -C) search benchmark (Step 2).
#
# Times pirbaba-ripgrep printing context lines around matches, in the
# shared bench style: one verification run, warmup runs (untimed), then
# RUNS timed runs, reporting min and mean wall-clock milliseconds plus
# the output-line count from the verification run. Cases measured:
#
#   1. baseline       -F needle, no context (scan + match output only)
#   2. after          -F -A CTX needle, sparse matches, separated groups
#   3. before         -F -B CTX needle, sparse matches, separated groups
#   4. both           -F -C CTX needle, sparse matches, separated groups
#   5. both + numbers -F -C CTX -n needle (context formatting with -n)
#   6. wide           -F -C WIDE needle, sparse matches, large windows
#   7. dense/overlap  -F -C CTX needle, matches close enough that the
#                     context windows overlap and merge into one group
#                     (no "--" separators, almost every line printed)
#   8. absent         -F -C CTX absent-needle (full scan, exit 1, and
#                     no context may be invented for a non-match)
#
# Correctness gate before timing: with the generated corpora the exact
# expected output-line count (match lines + context lines + "--" group
# separators, windows clipped at file boundaries and merged when they
# overlap or touch) is computed independently in awk, and a case whose
# count differs fails instead of being timed -- a fast-but-wrong context
# implementation must not look good. If a reference `rg` is available it
# is timed on the identical cases and held to the same counts. With a
# user-supplied target the expected counts are unknown, so only exit
# codes are checked for prg and counts are cross-checked against rg.
#
# Timings are informational only, never a pass/fail gate; the script
# fails only on an unexpected exit code (0 = match, 1 = no match,
# 2+ = error) or a wrong output-line count.
#
# Usage:
#   bench/step2_context.sh [needle] [target]
#
#   needle   literal string to search for        (default: needle)
#   target   file to search                      (default: generated
#            sparse haystack, needle every 1000 lines, plus a generated
#            dense haystack for the overlap case; when a target is
#            given it is used for every case and the needle should
#            occur in it)
#
# Env:
#   PRG          path to pirbaba-ripgrep binary  (default: ./pirbaba-ripgrep)
#   RG           reference ripgrep binary, or "none" (default: rg)
#   RUNS         timed runs per case             (default: 10)
#   WARMUP       untimed warmup runs per case    (default: 2)
#   LINES        lines in the sparse haystack    (default: 200000)
#   DENSE_LINES  lines in the dense haystack     (default: 50000)
#   DENSE_EVERY  needle spacing in dense haystack (default: 5; keep it
#                <= 2*CTX+1 so the context windows really overlap)
#   CTX          context lines for -A/-B/-C      (default: 3)
#   WIDE         context lines for the wide case (default: 10)
#   NEEDLE       needle, if not given as an argument (default: needle)
#
# Run from the repo root, same convention as tests/cases/*.sh.

set -u

PRG=${PRG:-./pirbaba-ripgrep}
RG=${RG:-rg}
RUNS=${RUNS:-10}
WARMUP=${WARMUP:-2}
LINES=${LINES:-200000}
DENSE_LINES=${DENSE_LINES:-50000}
DENSE_EVERY=${DENSE_EVERY:-5}
CTX=${CTX:-3}
WIDE=${WIDE:-10}
NEEDLE=${NEEDLE:-needle}
TARGET=""
BENCH_FAIL=0

usage() {
    echo "usage: bench/step2_context.sh [needle] [target]"
    echo "env: PRG RG RUNS WARMUP LINES DENSE_LINES DENSE_EVERY CTX WIDE NEEDLE (see header comment)"
}

while [ $# -gt 0 ]; do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --) shift; break ;;
        -*) echo "step2_context: unknown option: $1" >&2; usage >&2; exit 2 ;;
        *) break ;;
    esac
done
if [ $# -ge 1 ]; then NEEDLE=$1; shift; fi
if [ $# -ge 1 ]; then TARGET=$1; shift; fi
if [ $# -gt 0 ]; then
    echo "step2_context: too many arguments" >&2; usage >&2; exit 2
fi

# Numeric env knobs must be plain non-negative integers.
for _v in "$RUNS" "$WARMUP" "$LINES" "$DENSE_LINES" "$DENSE_EVERY" "$CTX" "$WIDE"; do
    case $_v in
        ''|*[!0-9]*)
            echo "step2_context: RUNS/WARMUP/LINES/DENSE_LINES/DENSE_EVERY/CTX/WIDE must be integers" >&2
            exit 2 ;;
    esac
done
# LINES >= 2000 so the sparse haystack holds at least two matches with
# separated context groups (and therefore at least one "--" separator).
if [ "$RUNS" -lt 1 ] || [ "$LINES" -lt 2000 ] || [ "$DENSE_LINES" -lt 100 ] \
    || [ "$DENSE_EVERY" -lt 2 ] || [ "$CTX" -lt 1 ] || [ "$WIDE" -lt 1 ]; then
    echo "step2_context: RUNS/CTX/WIDE must be >= 1, LINES >= 2000, DENSE_LINES >= 100, DENSE_EVERY >= 2" >&2
    exit 2
fi

if [ ! -x "$PRG" ]; then
    echo "step2_context: PRG is not executable: $PRG" >&2
    echo "step2_context: build first, or set PRG=/path/to/pirbaba-ripgrep" >&2
    exit 2
fi

TMP=$(mktemp -d) || { echo "step2_context: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT INT TERM

# gen_haystack <path> <lines> <every>
# Needle planted on every <every>-th line; filler must not contain it.
gen_haystack() {
    awk -v n="$2" -v every="$3" -v needle="$NEEDLE" 'BEGIN {
        for (i = 1; i <= n; i++) {
            if (i % every == 0)
                printf "line%06d %s in a haystack of ordinary words\n", i, needle
            else
                printf "line%06d the quick brown fox jumps over the lazy dog %d\n", i, i
        }
    }' >"$1"
}

# Default targets: sparse haystack (needle every 1000 lines, context
# groups far apart) and dense haystack (needle every DENSE_EVERY lines,
# context windows overlapping). A user target serves for both.
GENERATED=0
SPARSE=""
DENSE=""
if [ -z "$TARGET" ]; then
    GENERATED=1
    SPARSE="$TMP/sparse.txt"
    DENSE="$TMP/dense.txt"
    gen_haystack "$SPARSE" "$LINES" 1000 \
        || { echo "step2_context: sparse haystack generation failed" >&2; exit 2; }
    gen_haystack "$DENSE" "$DENSE_LINES" "$DENSE_EVERY" \
        || { echo "step2_context: dense haystack generation failed" >&2; exit 2; }
elif [ ! -e "$TARGET" ]; then
    echo "step2_context: target does not exist: $TARGET" >&2
    exit 2
else
    SPARSE=$TARGET
    DENSE=$TARGET
fi

ABSENT="zzz_absent_needle_zzz"
if [ "$ABSENT" = "$NEEDLE" ]; then ABSENT="${ABSENT}_x"; fi

# expected_lines <lines> <every> <before> <after>
# Exact output-line count for a generated haystack: every line inside
# some match window [match-before, match+after] (clipped to the file)
# prints once, however many windows cover it; groups of printed lines
# that do not touch are joined by one "--" separator line each, but
# only when context was requested (before+after > 0) -- a plain search
# prints no separators between matches.
expected_lines() {
    awk -v n="$1" -v every="$2" -v before="$3" -v after="$4" 'BEGIN {
        for (m = every; m <= n; m += every) {
            lo = m - before; if (lo < 1) lo = 1
            hi = m + after;  if (hi > n) hi = n
            for (i = lo; i <= hi; i++) printed[i] = 1
        }
        count = 0; groups = 0; prev = 0
        for (i = 1; i <= n; i++) {
            if (printed[i]) {
                count++
                if (!prev) groups++
                prev = 1
            } else {
                prev = 0
            }
        }
        if ((before + after > 0) && groups > 1) count += groups - 1
        print count
    }'
}

# now_ns -- nanosecond wall clock; falls back to whole seconds where
# `date +%N` is unsupported (prints a literal N).
now_ns() {
    _t=$(date +%s%N)
    case $_t in
        *N) echo $(( $(date +%s) * 1000000000 )) ;;
        *)  echo "$_t" ;;
    esac
}

# run_bench <label> <want-exit: 0|1|any> <want-lines: count|-1> <cmd...>
# One verification run (exit code and, when known, output-line count
# checked), WARMUP untimed runs, then RUNS timed runs with stdout
# discarded. A failed verification is a FAIL and is not timed.
run_bench() {
    _label=$1; _want=$2; _want_lines=$3; shift 3

    "$@" >"$TMP/out" 2>"$TMP/err"
    _code=$?
    _lines=$(wc -l <"$TMP/out" | tr -d ' ')
    _ok=1
    if [ "$_code" -ge 2 ]; then _ok=0; fi
    if [ "$_want" != "any" ] && [ "$_code" -ne "$_want" ]; then _ok=0; fi
    if [ "$_want_lines" -ge 0 ] && [ "$_lines" -ne "$_want_lines" ]; then _ok=0; fi
    if [ "$_ok" -eq 0 ]; then
        echo "FAIL $_label (exit $_code, want $_want; lines $_lines, want $_want_lines)"
        sed 's/^/    /' "$TMP/err" >&2
        BENCH_FAIL=1
        return
    fi
    # Remember the verified count so the rg twin of a user-target case
    # (expected count unknown) can be cross-checked against prg.
    LAST_LINES=$_lines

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
    printf '%-36s runs=%s min=%s ms mean=%s ms lines=%s\n' \
        "$_label" "$RUNS" "$_min_ms" "$_mean_ms" "$_lines"
}

# bench_case <label> <want-exit> <want-lines|-1> <args...>
# Runs one case for prg, then the identical case for rg when available.
# The arguments are the shared search invocation minus the binary, so
# both sides do exactly the same work. For a user target (want-lines
# -1) the rg run must reproduce prg's verified line count.
LAST_LINES=-1
bench_case() {
    _label=$1; _want=$2; _want_lines=$3; shift 3
    LAST_LINES=-1
    run_bench "prg $_label" "$_want" "$_want_lines" "$PRG" "$@"
    if [ "$HAVE_RG" -eq 1 ]; then
        if [ "$_want_lines" -lt 0 ]; then _want_lines=$LAST_LINES; fi
        run_bench "rg $_label (reference)" "$_want" "$_want_lines" "$RG" "$@"
    fi
}

HAVE_RG=0
if [ "$RG" != "none" ] && command -v "$RG" >/dev/null 2>&1; then
    HAVE_RG=1
fi

echo "step2_context: -A/-B/-C context search"
echo "  prg:    $PRG"
echo "  needle: $NEEDLE"
if [ "$GENERATED" -eq 1 ]; then
    echo "  sparse: generated haystack ($LINES lines, needle every 1000)"
    echo "  dense:  generated haystack ($DENSE_LINES lines, needle every $DENSE_EVERY)"
else
    echo "  target: $TARGET (sparse and dense cases alike)"
fi
echo "  ctx:    $CTX (wide $WIDE)"
echo "  runs:   $RUNS timed + $WARMUP warmup per case"
if [ "$HAVE_RG" -eq 0 ]; then
    echo "  (reference rg not available or RG=none; skipped)"
fi

# With generated haystacks the needle is known to occur and every
# output-line count is known exactly; with a user-supplied target
# accept match or no-match and cross-check counts against rg instead.
if [ "$GENERATED" -eq 1 ]; then
    _want=0
    _exp_base=$(expected_lines "$LINES" 1000 0 0)
    _exp_after=$(expected_lines "$LINES" 1000 0 "$CTX")
    _exp_before=$(expected_lines "$LINES" 1000 "$CTX" 0)
    _exp_both=$(expected_lines "$LINES" 1000 "$CTX" "$CTX")
    _exp_wide=$(expected_lines "$LINES" 1000 "$WIDE" "$WIDE")
    _exp_dense=$(expected_lines "$DENSE_LINES" "$DENSE_EVERY" "$CTX" "$CTX")
else
    _want=any
    _exp_base=-1; _exp_after=-1; _exp_before=-1
    _exp_both=-1; _exp_wide=-1; _exp_dense=-1
fi

bench_case "-F needle (baseline)"        "$_want" "$_exp_base"   -F "$NEEDLE" "$SPARSE"
bench_case "-F -A $CTX needle (sparse)"  "$_want" "$_exp_after"  -F -A "$CTX" "$NEEDLE" "$SPARSE"
bench_case "-F -B $CTX needle (sparse)"  "$_want" "$_exp_before" -F -B "$CTX" "$NEEDLE" "$SPARSE"
bench_case "-F -C $CTX needle (sparse)"  "$_want" "$_exp_both"   -F -C "$CTX" "$NEEDLE" "$SPARSE"
bench_case "-F -C $CTX -n needle"        "$_want" "$_exp_both"   -F -C "$CTX" -n "$NEEDLE" "$SPARSE"
bench_case "-F -C $WIDE needle (wide)"   "$_want" "$_exp_wide"   -F -C "$WIDE" "$NEEDLE" "$SPARSE"
bench_case "-F -C $CTX needle (dense)"   "$_want" "$_exp_dense"  -F -C "$CTX" "$NEEDLE" "$DENSE"
bench_case "-F -C $CTX absent (scan)"    1        0               -F -C "$CTX" "$ABSENT" "$SPARSE"

if [ "$BENCH_FAIL" -ne 0 ]; then
    echo "step2_context: FAIL (unexpected exit code or line count above)"
    exit 1
fi
echo "step2_context: done"
exit 0
