#!/bin/sh
# step3_parallel.sh -- Step 3 parallel benchmark: -j scaling, prg vs rg.
#
# Times pirbaba-ripgrep ($PRG) and reference ripgrep (rg) at each of
# -j1, -j2, -j4 and -j0 on the large corpus (by default the Step 2
# large corpus from bench/gen_corpus.sh: 1000 files x 1000 lines =
# 1,000,000 lines, the word "needle" planted every 100 lines, 10,000
# matching lines). -j0 means "auto" in rg (it picks the thread count);
# $PRG is invoked with the identical flag, so whatever -j0 means on
# each side is part of what is measured, and is labelled as such.
#
# Timing method is bench/run_bench.sh's, unchanged: one untimed warmup
# run, then RUNS timed runs, wall clock via `date +%s%N` (whole-second
# fallback), output discarded, integer mean ms/run. Identical pattern,
# corpus and -j value for both tools at each step. Variants run as
# sequential blocks (rg then prg at each -j), not interleaved, so slow
# machine-state drift (thermals, background load) can bias later rows;
# treat small differences between neighbouring rows as noise and
# re-run before publishing any number (docs/BENCH.md).
#
# Honesty rules:
#   * Correctness gate first: before any timing, every variant
#     (rg and prg at each -j) must exit 0 and print exactly the same
#     number of matching lines -- the expected count for a generated
#     corpus, else the rg -j1 count. Only the count is compared:
#     parallel output order is nondeterministic, so a byte diff would
#     fail honest tools. If any variant differs (including $PRG not
#     supporting -j yet), this script fails and prints no timings --
#     a fast-but-wrong or flag-rejecting search is not a result.
#   * ratio = prg_ms / rg_ms at the same -j (> 1.00 prg slower).
#     speedup = own -j1 ms / own -jN ms, per tool; it is reported
#     even when < 1.00 (parallel slower than serial -- thread and
#     merge overhead on a warm-cache corpus can do that), never
#     clamped or hidden.
#   * If rg or the prg binary is missing this prints SKIP and exits 0,
#     mirroring run_bench.sh: a missing reference is not a failure,
#     no corpus is generated and no number is invented.
#
# Usage (from the repo root, or anywhere -- paths resolve from $0):
#   bench/step3_parallel.sh
#   PRG=./pirbaba-ripgrep RUNS=5 bench/step3_parallel.sh
#   CORPUS=/path/to/tree PATTERN=needle bench/step3_parallel.sh
#
# Environment:
#   PRG            pirbaba-ripgrep binary   (default: ./pirbaba-ripgrep,
#                                            else <repo>/pirbaba-ripgrep)
#   RUNS           timed runs per variant   (default: 5, plus 1 warmup
#                                            and 1 gate run per variant)
#   CORPUS         existing file/dir to search instead of generating
#                  one; the gate then requires equal counts only
#   PATTERN        search pattern           (default: needle)
#   N_FILES        generated corpus files   (default: 1000)
#   LINES_PER_FILE generated lines per file (default: 1000)
#   NEEDLE_EVERY   needle every K-th line   (default: 100)
#   CORPUS_DIR     generate into this directory and keep it; it must
#                  be new or empty (stale files break the count gate)
#                  (default: a temp directory, deleted on exit)
#   KEEP_CORPUS    1 = keep the generated temp corpus, path printed
#                  (default: 0; ignored with CORPUS/CORPUS_DIR)
#
# Overriding the corpus size is for smoke runs only: the script says
# so, and the numbers then describe that corpus, never the large one.
# A small corpus also understates parallel gains (fixed thread-pool
# cost dominates), which is exactly why the default is the large one.
#
# Exit codes: 0 = bench completed or SKIP, 1 = correctness gate
# failed, 2 = usage/setup error. Timings are informational, never a
# pass/fail gate; CI remains the judge of correctness.

set -u

case ${1:-} in
    -h|--help)
        awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
        exit 0
        ;;
    '')
        ;;
    *)
        echo "step3_parallel: unknown argument: $1" >&2
        echo "usage: bench/step3_parallel.sh   (see --help)" >&2
        exit 2
        ;;
esac

RUNS=${RUNS:-5}
N_FILES=${N_FILES:-1000}
LINES_PER_FILE=${LINES_PER_FILE:-1000}
NEEDLE_EVERY=${NEEDLE_EVERY:-100}
CORPUS=${CORPUS:-}
CORPUS_DIR=${CORPUS_DIR:-}
KEEP_CORPUS=${KEEP_CORPUS:-0}
PATTERN=${PATTERN:-needle}
JOBS="1 2 4 0"

for _v in "$RUNS" "$N_FILES" "$LINES_PER_FILE" "$NEEDLE_EVERY"; do
    case $_v in
        ''|*[!0-9]*|0)
            echo "step3_parallel: RUNS/N_FILES/LINES_PER_FILE/NEEDLE_EVERY must be positive integers" >&2
            exit 2
            ;;
    esac
done
case $KEEP_CORPUS in
    0|1) ;;
    *)
        echo "step3_parallel: KEEP_CORPUS must be 0 or 1 (got: $KEEP_CORPUS)" >&2
        exit 2
        ;;
esac
if [ -z "$CORPUS" ] && [ "$NEEDLE_EVERY" -gt "$LINES_PER_FILE" ]; then
    echo "step3_parallel: NEEDLE_EVERY ($NEEDLE_EVERY) must be <= LINES_PER_FILE ($LINES_PER_FILE), else no file contains a needle" >&2
    exit 2
fi
if [ -n "$CORPUS" ] && [ ! -e "$CORPUS" ]; then
    echo "step3_parallel: corpus does not exist: $CORPUS" >&2
    exit 2
fi

# Resolve bench/ and the repo root from $0 so the script works from
# any working directory, not only the repo root.
case $0 in
    */*) _script_dir=${0%/*} ;;
    *)   _script_dir=. ;;
esac
[ -n "$_script_dir" ] || _script_dir=/
bench_dir=$(CDPATH= cd -- "$_script_dir" 2>/dev/null && pwd) || {
    echo "step3_parallel: cannot resolve script directory from: $0" >&2
    exit 2
}
repo_root=${bench_dir%/*}
[ -n "$repo_root" ] || repo_root=/

if [ -z "${PRG:-}" ]; then
    if [ -x ./pirbaba-ripgrep ]; then
        PRG=./pirbaba-ripgrep
    else
        PRG=$repo_root/pirbaba-ripgrep
    fi
fi

# --- SKIP checks, before generating a million lines for nothing ------
# Same semantics as run_bench.sh; rg is taken from PATH.
if ! command -v rg >/dev/null 2>&1; then
    echo "SKIP: reference rg not found in PATH; nothing to compare against."
    echo "      (install ripgrep -- this is not a failure, and no ratio is claimed)"
    exit 0
fi
if [ ! -x "$PRG" ]; then
    echo "SKIP: PRG binary not found or not executable: $PRG"
    echo "      build it first, or point PRG at the binary: PRG=/path/to/prg $0"
    exit 0
fi

echo "step3_parallel: pirbaba-ripgrep vs rg, -j scaling on large corpus"
echo "  date:    $(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || echo unknown)"
echo "  machine: $(uname -srm 2>/dev/null || echo unknown), cpus: $(nproc 2>/dev/null || echo unknown)"
echo "  rg:      $(command -v rg) ($(rg --version 2>/dev/null | head -n 1))"
echo "  prg:     $PRG"
echo "  pattern: $PATTERN"
echo "  jobs:    $JOBS  (-j0 = auto, each tool picks its own thread count)"
echo "  runs:    $RUNS timed + 1 warmup + 1 gate run, per variant, warm cache, output discarded"

# --- corpus ------------------------------------------------------------
tmpdir=
corpus=
expected=
cleanup() {
    if [ -n "$tmpdir" ]; then
        if [ -z "$CORPUS" ] && [ -z "$CORPUS_DIR" ] && [ "$KEEP_CORPUS" = "1" ]; then
            rm -f "$tmpdir/verify.out" "$tmpdir/verify.err"
        else
            rm -rf "$tmpdir"
        fi
    fi
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM

tmpdir=$(mktemp -d) || { echo "step3_parallel: mktemp failed" >&2; exit 2; }

if [ -n "$CORPUS" ]; then
    corpus=$CORPUS
    echo "  corpus:  $corpus (supplied; gate = equal match counts across all variants)"
else
    total_lines=$((N_FILES * LINES_PER_FILE))
    expected=$((N_FILES * (LINES_PER_FILE / NEEDLE_EVERY)))
    if [ -n "$CORPUS_DIR" ]; then
        corpus=$CORPUS_DIR
    else
        corpus=$tmpdir/corpus
    fi
    echo "  corpus:  $N_FILES files x $LINES_PER_FILE lines = $total_lines lines, needle every $NEEDLE_EVERY lines (expected $expected matching lines)"
    if [ "$N_FILES" -ne 1000 ] || [ "$LINES_PER_FILE" -ne 1000 ] || [ "$NEEDLE_EVERY" -ne 100 ]; then
        echo "  note:    corpus size overridden -- this is NOT the large corpus (1000 x 1000, needle every 100);"
        echo "           the numbers below describe only the corpus size printed above"
    fi
    echo "step3_parallel: generating corpus with bench/gen_corpus.sh ..."
    sh "$bench_dir/gen_corpus.sh" "$corpus" "$N_FILES" "$LINES_PER_FILE" "$NEEDLE_EVERY" || {
        echo "step3_parallel: corpus generation failed" >&2
        exit 2
    }
fi

# --- correctness gate: equal counts at every -j, before any timing ---
# count_matches <label> <command...>: sets _count and _code.
_count=0
_code=0
count_matches() {
    _label=$1
    shift
    "$@" >"$tmpdir/verify.out" 2>"$tmpdir/verify.err"
    _code=$?
    _count=$(wc -l <"$tmpdir/verify.out" | tr -d ' ')
    if [ "$_code" -ne 0 ]; then
        echo "FAIL step3_parallel correctness gate: $_label exited $_code (expected 0, $_count matching lines printed)" >&2
        if [ -s "$tmpdir/verify.err" ]; then
            head -n 20 "$tmpdir/verify.err" | sed 's/^/    /' >&2
        fi
        return 1
    fi
    return 0
}

ref_count=
for j in $JOBS; do
    for tool in rg prg; do
        if [ "$tool" = rg ]; then
            count_matches "rg  -j$j" rg "-j$j" "$PATTERN" "$corpus" || {
                echo "step3_parallel: correctness gate failed; no timing, no ratio" >&2
                exit 1
            }
        else
            count_matches "prg -j$j" "$PRG" "-j$j" "$PATTERN" "$corpus" || {
                echo "step3_parallel: correctness gate failed; no timing, no ratio" >&2
                echo "      (if prg does not support -j yet, that is the Step 3 work this bench measures)" >&2
                exit 1
            }
        fi
        if [ -z "$ref_count" ]; then
            ref_count=$_count
            if [ -n "$expected" ] && [ "$ref_count" -ne "$expected" ]; then
                echo "FAIL step3_parallel correctness gate: rg -j$j printed $ref_count matching lines, expected $expected" >&2
                echo "step3_parallel: correctness gate failed; no timing, no ratio" >&2
                exit 1
            fi
        elif [ "$_count" -ne "$ref_count" ]; then
            echo "FAIL step3_parallel correctness gate: $tool -j$j printed $_count matching lines, expected $ref_count (rg -j1 count)" >&2
            echo "step3_parallel: correctness gate failed; no timing, no ratio" >&2
            exit 1
        fi
        echo "  gate:    $tool -j$j OK ($_count matching lines, exit 0)"
    done
done

# --- timing helpers, verbatim method from bench/run_bench.sh ---------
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
# One warmup run first (untimed) so caches are equally warm.
avg_ms=0
last_status=0
time_tool() {
    _label=$1
    shift

    "$@" >/dev/null 2>&1
    last_status=$?

    _total=0
    _i=0
    while [ "$_i" -lt "$RUNS" ]; do
        _start=$(now_ms)
        "$@" >/dev/null 2>&1
        last_status=$?
        _end=$(now_ms)
        _elapsed=$((_end - _start))
        [ "$_elapsed" -lt 0 ] && _elapsed=0
        _total=$((_total + _elapsed))
        _i=$((_i + 1))
    done
    avg_ms=$((_total / RUNS))
    echo "  $_label: ${avg_ms} ms/run  (total ${_total} ms over ${RUNS} runs, last exit ${last_status})"
}

# --- time every variant, rg then prg at each -j -----------------------
rg_ms_1=0; rg_ms_2=0; rg_ms_4=0; rg_ms_0=0
prg_ms_1=0; prg_ms_2=0; prg_ms_4=0; prg_ms_0=0
warn=0

for j in $JOBS; do
    echo "step3_parallel: timing -j$j ..."
    time_tool "rg  -j$j" rg "-j$j" "$PATTERN" "$corpus"
    [ "$last_status" -gt 1 ] && warn=1
    case $j in
        1) rg_ms_1=$avg_ms ;; 2) rg_ms_2=$avg_ms ;;
        4) rg_ms_4=$avg_ms ;; 0) rg_ms_0=$avg_ms ;;
    esac

    time_tool "prg -j$j" "$PRG" "-j$j" "$PATTERN" "$corpus"
    [ "$last_status" -gt 1 ] && warn=1
    case $j in
        1) prg_ms_1=$avg_ms ;; 2) prg_ms_2=$avg_ms ;;
        4) prg_ms_4=$avg_ms ;; 0) prg_ms_0=$avg_ms ;;
    esac
done

# --- report -------------------------------------------------------------
# print_row <j> <rg_ms> <prg_ms>
print_row() {
    awk -v j="$1" -v rg="$2" -v prg="$3" -v rg1="$rg_ms_1" -v prg1="$prg_ms_1" 'BEGIN {
        if (rg <= 0 || prg <= 0) {
            printf "  -j%-2s %8d %8d   ratio n/a (a run measured 0 ms -- corpus too small or clock too coarse)\n", j, rg, prg
        } else {
            printf "  -j%-2s %8d %8d   ratio %.2fx   speedup vs own -j1: rg %.2fx, prg %.2fx\n", \
                j, rg, prg, prg / rg, (rg1 > 0 ? rg1 / rg : 0), (prg1 > 0 ? prg1 / prg : 0)
        }
    }'
}

echo "step3_parallel: results (mean ms/run over $RUNS runs, warm cache)"
echo "       rg_ms   prg_ms"
print_row 1 "$rg_ms_1" "$prg_ms_1"
print_row 2 "$rg_ms_2" "$prg_ms_2"
print_row 4 "$rg_ms_4" "$prg_ms_4"
print_row 0 "$rg_ms_0" "$prg_ms_0"
echo "  ratio = prg/rg at same -j (>1.00 prg slower, <1.00 prg faster);"
echo "  speedup <1.00 means that -j was slower than -j1 for that tool; -j0 is auto."

if [ -z "$CORPUS" ] && { [ -n "$CORPUS_DIR" ] || [ "$KEEP_CORPUS" = "1" ]; }; then
    echo "step3_parallel: corpus kept at: $corpus"
fi
if [ "$warn" -ne 0 ]; then
    echo "step3_parallel: warning: a timed run exited >1; timings may not be comparable" >&2
fi
echo "step3_parallel: done (mean-based, warm-cache, this machine and corpus only)"
exit 0
