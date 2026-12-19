#!/bin/sh
# step2_nomatch.sh -- Step 2 no-match / literal-prefilter benchmark.
#
# Every case below is a guaranteed no-match search (exit 1, empty
# stdout) over a generated corpus, so the timing measures pure scan /
# reject cost with no output cost mixed in. The cases are chosen to
# separate what a literal prefilter can and cannot do:
#
#   1. literal-absent        -F absent needle (near-miss prefixes of it
#                            are planted in the corpus): the plain
#                            literal-scan baseline.
#   2. regex-absent-literal  regex whose required literal is absent:
#                            the case a prefilter should make fast by
#                            rejecting the corpus without running the
#                            regex engine line by line.
#   3. regex-absent-alt      alternation of two absent literals: tests
#                            multi-literal prefilter extraction.
#   4. regex-anchored-absent anchored absent literal: prefilter plus
#                            anchor handling.
#   5. regex-prefilter-hit   required literal ("needle") occurs on many
#                            lines but the full regex never matches:
#                            the prefilter cannot reject, so this is
#                            the honest worst case for prefiltering.
#   6. regex-no-literal      character classes only, no extractable
#                            required literal: the engine must scan;
#                            a prefilter must not (and cannot) help.
#   7. literal-absent-ci     case-insensitive absent literal: tests
#                            whether case folding disables the fast path.
#
# Reading the result: if the prefilter works, cases 2-4 should cost
# roughly case 1 (literal scan), while 5-6 stay at full regex-scan
# cost. If 2-4 cost like 5-6, the prefilter is not rejecting.
#
# If a reference `rg` is available it is timed on the identical cases.
# Set BASELINE=/path/to/old-binary to also time a pre-prefilter build
# of pirbaba-ripgrep on the identical cases for a before/after pair.
#
# Timings are informational only, never a pass/fail gate (see
# docs/BENCH.md: warm cache, whole-process wall clock, stdout to
# /dev/null; raise RUNS/WARMUP for publishable numbers). The script
# fails only if a case stops being a clean no-match (exit != 1 or
# non-empty stdout), which would invalidate the measurement.
#
# Usage:
#   bench/step2_nomatch.sh [target]
#
#   target   file to search instead of the generated corpus. It must
#            contain no match for any case above, or the verification
#            run fails the bench (by design).
#
# Env:
#   PRG       path to pirbaba-ripgrep binary      (default: ./pirbaba-ripgrep)
#   BASELINE  optional older pirbaba-ripgrep      (default: unset, skipped)
#   RG        reference ripgrep binary, or "none" (default: rg)
#   RUNS      timed runs per case                 (default: 5)
#   WARMUP    untimed warmup runs per case        (default: 1)
#   LINES     lines in the generated corpus       (default: 200000)
#   KEEP      1 = keep the generated corpus       (default: 0)
#
# Run from the repo root, same convention as bench/bench_literal.sh.

set -u

PRG=${PRG:-./pirbaba-ripgrep}
BASELINE=${BASELINE:-}
RG=${RG:-rg}
RUNS=${RUNS:-5}
WARMUP=${WARMUP:-1}
LINES=${LINES:-200000}
KEEP=${KEEP:-0}
TARGET=""
BENCH_FAIL=0

usage() {
    echo "usage: bench/step2_nomatch.sh [target]"
    echo "env: PRG BASELINE RG RUNS WARMUP LINES KEEP (see header comment)"
}

while [ $# -gt 0 ]; do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --) shift; break ;;
        -*) echo "step2_nomatch: unknown option: $1" >&2; usage >&2; exit 2 ;;
        *) break ;;
    esac
done
if [ $# -ge 1 ]; then TARGET=$1; shift; fi
if [ $# -gt 0 ]; then
    echo "step2_nomatch: too many arguments" >&2; usage >&2; exit 2
fi

# Numeric env knobs must be plain non-negative integers.
for _v in "$RUNS" "$WARMUP" "$LINES"; do
    case $_v in
        ''|*[!0-9]*)
            echo "step2_nomatch: RUNS/WARMUP/LINES must be integers" >&2
            exit 2 ;;
    esac
done
if [ "$RUNS" -lt 1 ] || [ "$LINES" -lt 1 ]; then
    echo "step2_nomatch: RUNS and LINES must be >= 1" >&2
    exit 2
fi

if [ ! -x "$PRG" ]; then
    echo "step2_nomatch: PRG is not executable: $PRG" >&2
    echo "step2_nomatch: build first, or set PRG=/path/to/pirbaba-ripgrep" >&2
    exit 2
fi
if [ -n "$BASELINE" ] && [ ! -x "$BASELINE" ]; then
    echo "step2_nomatch: BASELINE is not executable: $BASELINE" >&2
    exit 2
fi

TMP=$(mktemp -d) || { echo "step2_nomatch: mktemp failed" >&2; exit 2; }
cleanup() {
    if [ "$KEEP" != "1" ]; then
        rm -rf "$TMP"
    fi
}
trap cleanup EXIT INT TERM

# Generated corpus: deterministic, no case below matches it.
#  - "needle" occurs often but is never followed by a digit
#    (case 5: prefilter hit, regex fail).
#  - Near-miss prefixes "zzz_absent_needl" / "zzz_absent" occur, but
#    the full absent needle "zzz_absent_needle_zzz" never does
#    (cases 1-4, 7: partial-match cost without a match).
#  - No [qzx] byte is immediately followed by a digit
#    (case 6: class-only regex, no extractable literal).
GENERATED=0
if [ -z "$TARGET" ]; then
    TARGET="$TMP/corpus.txt"
    GENERATED=1
    awk -v n="$LINES" 'BEGIN {
        for (i = 1; i <= n; i++) {
            r = i % 10
            if      (r == 0) printf "line%06d needle in a haystack of ordinary words %d\n", i, i
            else if (r == 1) printf "line%06d zzz_absent_needl partial prefix near miss %d\n", i, i
            else if (r == 2) printf "line%06d zzz_absent token and qqq_absent token %d\n", i, i
            else if (r == 3) printf "line%06d needle haystack needle haystack %d\n", i, i
            else             printf "line%06d the quick brown fox jumps over the lazy dog %d\n", i, i
        }
    }' >"$TARGET" || { echo "step2_nomatch: corpus generation failed" >&2; exit 2; }
elif [ ! -f "$TARGET" ]; then
    echo "step2_nomatch: target is not a file: $TARGET" >&2
    exit 2
fi

CORPUS_BYTES=$(wc -c <"$TARGET" | tr -d ' ')
CORPUS_LINES=$(wc -l <"$TARGET" | tr -d ' ')

# now_ns -- nanosecond wall clock; falls back to whole seconds where
# `date +%N` is unsupported (prints a literal N).
now_ns() {
    _t=$(date +%s%N 2>/dev/null)
    case $_t in
        ''|*[!0-9]*) echo $(( $(date +%s) * 1000000000 )) ;;
        *)           echo "$_t" ;;
    esac
}

# run_bench <label> <cmd...>
# One verification run (must be a clean no-match: exit 1, empty
# stdout), WARMUP untimed runs, then RUNS timed runs with stdout
# discarded. Every run's exit code is checked, so a case that starts
# matching (or erroring) mid-bench fails instead of timing garbage.
run_bench() {
    _label=$1; shift

    "$@" >"$TMP/out" 2>"$TMP/err"
    _code=$?
    if [ "$_code" -ne 1 ] || [ -s "$TMP/out" ]; then
        echo "FAIL $_label (exit $_code, want 1 with empty stdout)"
        sed 's/^/    /' "$TMP/err" >&2
        BENCH_FAIL=1
        return
    fi

    _i=0
    while [ "$_i" -lt "$WARMUP" ]; do
        "$@" >/dev/null 2>&1
        _code=$?
        if [ "$_code" -ne 1 ]; then
            echo "FAIL $_label (warmup exit $_code, want 1)"
            BENCH_FAIL=1
            return
        fi
        _i=$(( _i + 1 ))
    done

    _total=0
    _min=""
    _max=0
    _times=""
    _i=0
    while [ "$_i" -lt "$RUNS" ]; do
        _start=$(now_ns)
        "$@" >/dev/null 2>&1
        _code=$?
        _end=$(now_ns)
        if [ "$_code" -ne 1 ]; then
            echo "FAIL $_label (timed exit $_code, want 1)"
            BENCH_FAIL=1
            return
        fi
        _elapsed=$(( _end - _start ))
        if [ "$_elapsed" -lt 0 ]; then _elapsed=0; fi
        _total=$(( _total + _elapsed ))
        _times="$_times $_elapsed"
        if [ -z "$_min" ] || [ "$_elapsed" -lt "$_min" ]; then
            _min=$_elapsed
        fi
        if [ "$_elapsed" -gt "$_max" ]; then
            _max=$_elapsed
        fi
        _i=$(( _i + 1 ))
    done

    # Median from the sorted per-run times (docs/BENCH.md: median is
    # the primary figure, min/max/mean secondary).
    _median=$(printf '%s\n' $_times | sort -n | awk -v r="$RUNS" '
        { a[NR] = $1 }
        END {
            if (r % 2 == 1) m = a[(r + 1) / 2]
            else            m = (a[r / 2] + a[r / 2 + 1]) / 2
            printf "%.0f", m
        }')
    _median_ms=$(awk -v ns="$_median" 'BEGIN { printf "%.3f", ns / 1000000 }')
    _min_ms=$(awk -v ns="$_min" 'BEGIN { printf "%.3f", ns / 1000000 }')
    _max_ms=$(awk -v ns="$_max" 'BEGIN { printf "%.3f", ns / 1000000 }')
    _mean_ms=$(awk -v ns="$_total" -v r="$RUNS" \
        'BEGIN { printf "%.3f", ns / r / 1000000 }')
    if [ "$_total" -gt 0 ]; then
        _mib_s=$(awk -v b="$CORPUS_BYTES" -v r="$RUNS" -v ns="$_total" \
            'BEGIN { printf "%.1f", b * r * 1000000000 / ns / 1048576 }')
    else
        _mib_s="n/a"
    fi
    printf '%-34s runs=%s median=%s ms min=%s max=%s mean=%s %s MiB/s\n' \
        "$_label" "$RUNS" "$_median_ms" "$_min_ms" "$_max_ms" \
        "$_mean_ms" "$_mib_s"
}

# run_cases <prefix> <binary>
# The identical no-match case set for prg, an optional baseline
# build, and reference rg. Flags used (-F, -i) mean the same on all
# three; patterns stay inside the Step 1 regex subset.
run_cases() {
    _prefix=$1
    _bin=$2
    run_bench "$_prefix literal-absent"        "$_bin" -F 'zzz_absent_needle_zzz' "$TARGET"
    run_bench "$_prefix regex-absent-literal"  "$_bin" 'zzz_absent_needle_zzz[0-9]+' "$TARGET"
    run_bench "$_prefix regex-absent-alt"      "$_bin" '(zzz_absent_needle_zzz|qqq_absent_needle_qqq)[0-9]+' "$TARGET"
    run_bench "$_prefix regex-anchored-absent" "$_bin" '^zzz_absent_needle_zzz[0-9]+$' "$TARGET"
    run_bench "$_prefix regex-prefilter-hit"   "$_bin" 'needle[0-9]+' "$TARGET"
    run_bench "$_prefix regex-no-literal"      "$_bin" '[qzx][0-9]+[wv]' "$TARGET"
    run_bench "$_prefix literal-absent-ci"     "$_bin" -i -F 'ZZZ_ABSENT_NEEDLE_ZZZ' "$TARGET"
}

echo "step2_nomatch: no-match / literal-prefilter bench (all cases exit 1)"
echo "  prg:    $PRG"
if [ -n "$BASELINE" ]; then
    echo "  base:   $BASELINE"
fi
if [ "$GENERATED" -eq 1 ]; then
    echo "  corpus: generated ($CORPUS_LINES lines, $CORPUS_BYTES bytes)"
else
    echo "  corpus: $TARGET ($CORPUS_LINES lines, $CORPUS_BYTES bytes)"
fi
echo "  runs:   $RUNS timed + $WARMUP warmup per case, warm cache, stdout discarded"
echo

run_cases "prg" "$PRG"

if [ -n "$BASELINE" ]; then
    echo
    run_cases "base" "$BASELINE"
fi

# Reference ripgrep on the identical cases, when available.
echo
if [ "$RG" != "none" ] && command -v "$RG" >/dev/null 2>&1; then
    run_cases "rg" "$RG"
else
    echo "  (reference rg not available or RG=none; skipped)"
fi

if [ "$GENERATED" -eq 1 ] && [ "$KEEP" = "1" ]; then
    echo "corpus kept at: $TARGET"
fi
if [ "$BENCH_FAIL" -ne 0 ]; then
    echo "step2_nomatch: FAIL (a case was not a clean no-match; timings invalid)"
    exit 1
fi
echo "step2_nomatch: done"
exit 0
