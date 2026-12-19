#!/bin/sh
# step2_large.sh -- Step 2 large-corpus benchmark: pirbaba-ripgrep vs rg.
#
# Generates the Step 2 large corpus with bench/gen_corpus.sh --
# 1000 files x 1000 lines = 1,000,000 lines, the word "needle" planted
# every 100 lines (10 per file, 10,000 matching lines in total) -- then
# times both tools on it with bench/run_bench.sh.
#
# Honesty rules (docs/BENCH.md):
#   * Correctness gate first: before any timing, both tools must report
#     exactly the expected number of matching lines and exit 0 on the
#     identical plain invocation "PATTERN CORPUS". If either differs,
#     this script fails and prints no ratio -- a fast-but-wrong search
#     is not a benchmark result.
#   * The ratio is whatever run_bench.sh measures and prints:
#     ratio = mean prg ms / mean rg ms over RUNS timed runs, after one
#     untimed warmup each, output discarded, warm page cache. It is a
#     mean, not the median docs/BENCH.md prefers for published results,
#     and it is valid only for this corpus, this pattern, this machine.
#     ratio > 1.00 means prg is slower; publish it as measured.
#   * No flags are passed to either tool, so rg runs with its defaults
#     (including parallel directory walking) while prg runs as built.
#     That difference is part of the measured ratio, not hidden by it.
#     The generated corpus has no hidden, binary, or ignored files, so
#     ignore/hidden handling does not affect the counts.
#   * If rg or the prg binary is missing this prints SKIP and exits 0,
#     mirroring run_bench.sh: a missing reference is not a failure, and
#     no corpus is generated and no number is invented in that case.
#
# Usage (from the repo root, or anywhere -- paths resolve from $0):
#   bench/step2_large.sh
#   PRG=./pirbaba-ripgrep RUNS=5 bench/step2_large.sh
#
# Environment:
#   PRG           pirbaba-ripgrep binary   (default: ./pirbaba-ripgrep,
#                                           else <repo>/pirbaba-ripgrep)
#   RUNS          timed runs per tool      (default: 5, plus run_bench's
#                                           1 warmup and this script's
#                                           1 verification run each)
#   N_FILES       corpus files             (default: 1000)
#   LINES_PER_FILE corpus lines per file   (default: 1000)
#   NEEDLE_EVERY  needle every K-th line   (default: 100)
#   CORPUS_DIR    generate into this directory and keep it; it must be
#                 new or empty (stale files would break the count gate)
#                 (default: a temp directory, deleted on exit)
#   KEEP_CORPUS   1 = keep the generated temp corpus, path is printed
#                 (default: 0; ignored when CORPUS_DIR is set)
#
# Overriding N_FILES / LINES_PER_FILE / NEEDLE_EVERY is for smoke runs
# only: the script then says so, and the ratio describes that smaller
# corpus, never the Step 2 large corpus.
#
# Exit codes: 0 = bench completed or SKIP, 1 = correctness gate failed,
# 2 = usage/setup error. Timings are informational, never a pass/fail
# gate; CI remains the judge of correctness.

set -u

case ${1:-} in
    -h|--help)
        awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
        exit 0
        ;;
    '')
        ;;
    *)
        echo "step2_large: unknown argument: $1" >&2
        echo "usage: bench/step2_large.sh   (see --help)" >&2
        exit 2
        ;;
esac

RUNS=${RUNS:-5}
N_FILES=${N_FILES:-1000}
LINES_PER_FILE=${LINES_PER_FILE:-1000}
NEEDLE_EVERY=${NEEDLE_EVERY:-100}
CORPUS_DIR=${CORPUS_DIR:-}
KEEP_CORPUS=${KEEP_CORPUS:-0}
PATTERN=needle

for _v in "$RUNS" "$N_FILES" "$LINES_PER_FILE" "$NEEDLE_EVERY"; do
    case $_v in
        ''|*[!0-9]*|0)
            echo "step2_large: RUNS/N_FILES/LINES_PER_FILE/NEEDLE_EVERY must be positive integers" >&2
            exit 2
            ;;
    esac
done
case $KEEP_CORPUS in
    0|1) ;;
    *)
        echo "step2_large: KEEP_CORPUS must be 0 or 1 (got: $KEEP_CORPUS)" >&2
        exit 2
        ;;
esac
if [ "$NEEDLE_EVERY" -gt "$LINES_PER_FILE" ]; then
    echo "step2_large: NEEDLE_EVERY ($NEEDLE_EVERY) must be <= LINES_PER_FILE ($LINES_PER_FILE), else no file contains a needle" >&2
    exit 2
fi

# Resolve bench/ and the repo root from $0 so the script works from any
# working directory, not only the repo root.
case $0 in
    */*) _script_dir=${0%/*} ;;
    *)   _script_dir=. ;;
esac
[ -n "$_script_dir" ] || _script_dir=/
bench_dir=$(CDPATH= cd -- "$_script_dir" 2>/dev/null && pwd) || {
    echo "step2_large: cannot resolve script directory from: $0" >&2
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

# --- SKIP checks, before generating a million lines for nothing --------
# Same semantics as run_bench.sh; rg is taken from PATH because that is
# what run_bench.sh invokes.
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

total_lines=$((N_FILES * LINES_PER_FILE))
needles_per_file=$((LINES_PER_FILE / NEEDLE_EVERY))
expected=$((N_FILES * needles_per_file))

echo "step2_large: pirbaba-ripgrep vs rg, large corpus"
echo "  date:    $(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || echo unknown)"
echo "  machine: $(uname -srm 2>/dev/null || echo unknown)"
echo "  rg:      $(command -v rg) ($(rg --version 2>/dev/null | head -n 1))"
echo "  prg:     $PRG"
echo "  corpus:  $N_FILES files x $LINES_PER_FILE lines = $total_lines lines, needle every $NEEDLE_EVERY lines"
echo "  pattern: $PATTERN (expected $expected matching lines)"
echo "  runs:    $RUNS timed + 1 warmup (run_bench) + 1 verification (here), per tool, warm cache"
if [ "$N_FILES" -ne 1000 ] || [ "$LINES_PER_FILE" -ne 1000 ] || [ "$NEEDLE_EVERY" -ne 100 ]; then
    echo "  note:    corpus size overridden -- this is NOT the Step 2 large corpus (1000 x 1000, needle every 100);"
    echo "           the ratio below describes only the corpus size printed above"
fi

# --- corpus --------------------------------------------------------------
tmpdir=
corpus=
cleanup() {
    if [ -n "$tmpdir" ]; then
        if [ -z "$CORPUS_DIR" ] && [ "$KEEP_CORPUS" = "1" ]; then
            rm -f "$tmpdir/verify.out" "$tmpdir/verify.err"
        else
            rm -rf "$tmpdir"
        fi
    fi
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM

tmpdir=$(mktemp -d) || { echo "step2_large: mktemp failed" >&2; exit 2; }
if [ -n "$CORPUS_DIR" ]; then
    corpus=$CORPUS_DIR
else
    corpus=$tmpdir/corpus
fi

echo "step2_large: generating corpus with bench/gen_corpus.sh ..."
sh "$bench_dir/gen_corpus.sh" "$corpus" "$N_FILES" "$LINES_PER_FILE" "$NEEDLE_EVERY" || {
    echo "step2_large: corpus generation failed" >&2
    exit 2
}

# --- correctness gate: exact counts before any timing --------------------
# count_matches <label> <command...>: sets _count and _code, returns
# non-zero (after printing why) unless the command exits 0 and prints
# exactly $expected lines.
_count=0
_code=0
count_matches() {
    _label=$1
    shift
    "$@" >"$tmpdir/verify.out" 2>"$tmpdir/verify.err"
    _code=$?
    _count=$(wc -l <"$tmpdir/verify.out" | tr -d ' ')
    if [ "$_code" -ne 0 ] || [ "$_count" -ne "$expected" ]; then
        echo "FAIL step2_large correctness gate: $_label exited $_code and printed $_count matching lines, expected exit 0 and $expected lines" >&2
        if [ -s "$tmpdir/verify.err" ]; then
            head -n 20 "$tmpdir/verify.err" | sed 's/^/    /' >&2
        fi
        return 1
    fi
    echo "  gate:    $_label OK ($_count matching lines, exit 0)"
    return 0
}

# Identical plain invocation for both tools, exactly as run_bench.sh
# will time them: no flags on either side.
count_matches "rg " rg "$PATTERN" "$corpus" || {
    echo "step2_large: correctness gate failed; no timing, no ratio" >&2
    exit 1
}
count_matches "prg" "$PRG" "$PATTERN" "$corpus" || {
    echo "step2_large: correctness gate failed; no timing, no ratio" >&2
    exit 1
}

# --- timing + ratio, delegated to run_bench.sh ---------------------------
echo "step2_large: timing with bench/run_bench.sh (mean ms/run; ratio = prg/rg, >1.00 prg slower) ..."
PRG=$PRG RUNS=$RUNS sh "$bench_dir/run_bench.sh" "$corpus" "$PATTERN"
_status=$?

if [ -n "$CORPUS_DIR" ]; then
    echo "step2_large: corpus kept at: $corpus"
elif [ "$KEEP_CORPUS" = "1" ]; then
    echo "step2_large: corpus kept at: $corpus"
fi

if [ "$_status" -ne 0 ]; then
    echo "step2_large: run_bench.sh exited $_status" >&2
    exit "$_status"
fi
echo "step2_large: done (ratio above is mean-based, warm-cache, this machine and corpus only)"
exit 0
