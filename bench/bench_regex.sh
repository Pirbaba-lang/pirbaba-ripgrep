#!/bin/sh
# bench_regex.sh -- regex search benchmark for pirbaba-ripgrep.
#
# Generates a deterministic corpus (unless BENCH_FILE is given), then times
# a fixed set of regex searches covering the Step 1 engine subset: dot,
# star, plus, character class, negated class, anchors, alternation,
# grouping and the \d escape. Each pattern is also run once untimed to
# count matching lines; when ripgrep (rg) is available the counts are
# cross-checked against it, so a fast-but-wrong engine cannot look good.
#
# Usage (from the repo root):
#   PRG=./pirbaba-ripgrep bench/bench_regex.sh [corpus-file]
#
# Environment:
#   PRG          binary under test        (default: ./pirbaba-ripgrep)
#   RG           reference ripgrep binary (default: rg, if on PATH)
#   BENCH_FILE   corpus file to search    (default: generated temp file;
#                                          a positional argument wins)
#   BENCH_LINES  generated corpus lines   (default: 200000)
#   BENCH_RUNS   timed runs per pattern   (default: 5)
#   BENCH_WARMUP warmup runs per pattern  (default: 1)
#   CHECK        1 = verify counts vs rg  (default: 1 when rg is present)
#   KEEP         1 = keep generated corpus (path is printed)
#
# Exit codes: 0 = bench completed, 1 = search/count failure, 2 = usage/setup.
# Timings are wall-clock milliseconds per run (min and average) plus
# throughput in MiB/s over the corpus. This is a local measurement tool,
# not a correctness gate; CI remains the judge of correctness.

set -u

PRG=${PRG:-./pirbaba-ripgrep}
RG=${RG:-rg}
BENCH_LINES=${BENCH_LINES:-200000}
BENCH_RUNS=${BENCH_RUNS:-5}
BENCH_WARMUP=${BENCH_WARMUP:-1}
CHECK=${CHECK:-1}
KEEP=${KEEP:-0}

case ${1:-} in
    -h|--help)
        awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
        exit 0
        ;;
    -*)
        echo "bench_regex: unknown option: $1" >&2
        echo "usage: bench_regex.sh [corpus-file]   (see --help)" >&2
        exit 2
        ;;
esac

for v in "$BENCH_LINES" "$BENCH_RUNS" "$BENCH_WARMUP"; do
    case $v in
        ''|*[!0-9]*)
            echo "bench_regex: BENCH_LINES/BENCH_RUNS/BENCH_WARMUP must be non-negative integers" >&2
            exit 2
            ;;
    esac
done
if [ "$BENCH_RUNS" -lt 1 ]; then
    echo "bench_regex: BENCH_RUNS must be at least 1" >&2
    exit 2
fi
if [ ! -x "$PRG" ]; then
    echo "bench_regex: PRG is not executable: $PRG" >&2
    echo "build it first, or point PRG at the binary" >&2
    exit 2
fi

have_rg=0
if [ "$CHECK" = "1" ] && command -v "$RG" >/dev/null 2>&1; then
    have_rg=1
fi

# --- corpus -------------------------------------------------------------
tmpdir=
corpus=${1:-${BENCH_FILE:-}}
if [ -z "$corpus" ]; then
    tmpdir=$(mktemp -d) || exit 2
    corpus="$tmpdir/corpus.txt"
    # Deterministic mix: every pattern below matches a known slice of the
    # lines, the rest is filler the engine must scan and reject.
    awk -v n="$BENCH_LINES" 'BEGIN {
        for (i = 1; i <= n; i++) {
            r = i % 10
            if      (r == 0) printf "line %d xneedle%d the quick brown fox jumps\n", i, i
            else if (r == 1) printf "start of record %d payload abc123 end\n", i
            else if (r == 2) printf "foo baz qux %d bar baz quux\n", i
            else if (r == 3) printf "Hello World %d colour color colr\n", i
            else if (r == 4) printf "date 2026-12-%02d time 12:34:56 id %d\n", (i % 28) + 1, i
            else if (r == 5) printf "aaabbbc aac abc aXc axc %d\n", i
            else if (r == 6) printf "lorem ipsum dolor sit amet %d consectetur\n", i
            else if (r == 7) printf "THE QUICK BROWN FOX %d JUMPS OVER\n", i
            else if (r == 8) printf "mixed Case Text with numb3rs %d inside\n", i
            else             printf "zzzz yyyy xxxx wwww %d vvvv uuuu\n", i
        }
    }' >"$corpus" || { echo "bench_regex: corpus generation failed" >&2; exit 2; }
elif [ ! -f "$corpus" ]; then
    echo "bench_regex: corpus file not found: $corpus" >&2
    exit 2
fi

cleanup() {
    if [ -n "$tmpdir" ] && [ "$KEEP" != "1" ]; then
        rm -rf "$tmpdir"
    fi
}
trap cleanup EXIT INT TERM

corpus_bytes=$(wc -c <"$corpus" | tr -d ' ')
corpus_lines=$(wc -l <"$corpus" | tr -d ' ')

echo "pirbaba-ripgrep regex bench"
echo "  binary : $PRG"
echo "  corpus : $corpus ($corpus_lines lines, $corpus_bytes bytes)"
echo "  runs   : $BENCH_RUNS timed + $BENCH_WARMUP warmup per pattern"
if [ "$have_rg" -eq 1 ]; then
    echo "  check  : match counts verified against $RG"
else
    echo "  check  : skipped (rg not found or CHECK=0)"
fi
echo

# now_ns: nanoseconds since epoch; falls back to whole seconds where
# date has no %N (then sub-second runs read as 0/1000 ms -- coarse but
# never silently wrong about which binary ran).
now_ns() {
    t=$(date +%s%N 2>/dev/null)
    case $t in
        ''|*[!0-9]*) echo $(( $(date +%s) * 1000000000 )) ;;
        *)           echo "$t" ;;
    esac
}

fail=0

# bench_pattern <label> <pattern> [nomatch]
# With "nomatch" the pattern is expected to match nothing: exit 1 and a
# zero count are success, and the timing measures a full-corpus scan
# that rejects every line.
bench_pattern() {
    label=$1
    pattern=$2
    want_code=0
    [ "${3:-}" = "nomatch" ] && want_code=1

    # Untimed run: exit code + matching-line count.
    count=$("$PRG" "$pattern" "$corpus" 2>/dev/null | wc -l | tr -d ' ')
    # The pipeline exit code is wc's; re-run for the real code only when
    # nothing matched, to tell "no match" (1) from "error" (2).
    if [ "$count" -eq 0 ]; then
        "$PRG" "$pattern" "$corpus" >/dev/null 2>&1
        code=$?
        if [ "$want_code" -eq 0 ] || [ "$code" -ne 1 ]; then
            echo "FAIL $label: pattern '$pattern' matched 0 lines (exit $code)"
            fail=1
            return
        fi
    elif [ "$want_code" -eq 1 ]; then
        echo "FAIL $label: pattern '$pattern' matched $count lines, expected none"
        fail=1
        return
    fi

    if [ "$have_rg" -eq 1 ]; then
        ref=$("$RG" --no-heading --no-line-number -e "$pattern" -- "$corpus" 2>/dev/null | wc -l | tr -d ' ')
        if [ "$ref" != "$count" ]; then
            echo "FAIL $label: pattern '$pattern' matched $count lines, $RG matched $ref"
            fail=1
            return
        fi
    fi

    i=0
    while [ "$i" -lt "$BENCH_WARMUP" ]; do
        "$PRG" "$pattern" "$corpus" >/dev/null 2>&1
        code=$?
        if [ "$code" -ne "$want_code" ]; then
            echo "FAIL $label: warmup run exited $code, expected $want_code"
            fail=1
            return
        fi
        i=$((i + 1))
    done

    total_ns=0
    min_ns=0
    i=0
    while [ "$i" -lt "$BENCH_RUNS" ]; do
        start=$(now_ns)
        "$PRG" "$pattern" "$corpus" >/dev/null 2>&1
        code=$?
        end=$(now_ns)
        if [ "$code" -ne "$want_code" ]; then
            echo "FAIL $label: timed run exited $code, expected $want_code"
            fail=1
            return
        fi
        elapsed=$((end - start))
        total_ns=$((total_ns + elapsed))
        if [ "$i" -eq 0 ] || [ "$elapsed" -lt "$min_ns" ]; then
            min_ns=$elapsed
        fi
        i=$((i + 1))
    done

    avg_ms=$(( total_ns / BENCH_RUNS / 1000000 ))
    min_ms=$(( min_ns / 1000000 ))
    if [ "$total_ns" -gt 0 ]; then
        mib_s=$(( corpus_bytes * BENCH_RUNS * 1000000000 / total_ns / 1048576 ))
    else
        mib_s=0
    fi
    printf '%-22s %-28s matches=%-8s min=%sms avg=%sms %s MiB/s\n' \
        "$label" "'$pattern'" "$count" "$min_ms" "$avg_ms" "$mib_s"
}

# One pattern per engine feature; all must match the generated corpus.
bench_pattern "class+plus"      'needle[0-9]+'
bench_pattern "negated-class"   '[^0-9]needle'
bench_pattern "anchors+star"    '^start.*end$'
bench_pattern "alternation"     '(foo|bar) baz'
bench_pattern "class-words"     '[A-Z][a-z]+ [0-9]+'
bench_pattern "digit-escape"    '\d+-\d+-\d+'
bench_pattern "plus+star"       'a+b*c'
bench_pattern "dot"             'col.r'
bench_pattern "no-match-scan"   'qzx[0-9]+wv' nomatch

echo
if [ -n "$tmpdir" ] && [ "$KEEP" = "1" ]; then
    echo "corpus kept at: $corpus"
fi
if [ "$fail" -ne 0 ]; then
    echo "bench_regex: FAILURES above (counts/exit codes); timings incomplete"
    exit 1
fi
echo "bench_regex: done"
exit 0
