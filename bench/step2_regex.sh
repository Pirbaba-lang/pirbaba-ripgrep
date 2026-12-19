#!/bin/sh
# step2_regex.sh -- Step 2 regex pattern benchmark: pirbaba-ripgrep vs rg.
#
# Times a fixed set of regex patterns against one corpus with BOTH
# binaries and reports, per pattern, the median wall-clock time of each
# and the ratio median(prg) / median(rg) (> 1.00 = prg slower,
# < 1.00 = prg faster). The pattern set stresses what Step 2 adds or
# hardens over the Step 1 subset (see bench/bench_regex.sh): counted
# repetition {m,n} / {m,} / {exact}, word-boundary and non-boundary
# assertions, non-capturing groups, lazy vs greedy dot-star, class
# escapes, and alternation with a trailing class -- plus one no-match
# pattern that forces a full-corpus scan rejecting every line.
#
# Honesty rules (docs/BENCH.md): before any timing, each pattern is run
# once untimed on both binaries and the matching-line counts and exit
# codes must agree, otherwise the pattern is reported FAIL and not
# timed -- a fast-but-wrong engine cannot look good. Warmup runs are
# untimed, timed runs interleave the two binaries (AB, BA, AB, ...) so
# machine drift is shared, and stdout goes to /dev/null for both.
# Timings are warm-cache, whole-process wall clock. This is a local
# measurement tool, not a correctness or speed gate; CI remains the
# judge of correctness and CI timings are smoke checks only.
#
# The generated corpus is pure ASCII on purpose: pirbaba-ripgrep's
# \w / \b are ASCII-only while rg's are Unicode-aware by default, so
# on ASCII input the two engines must agree exactly. If you supply
# your own corpus with non-ASCII text, a count mismatch on the
# boundary patterns may be that semantic difference, not a bug --
# the gate flags it either way and the timing pair is withheld.
#
# Usage (from the repo root):
#   PRG=./pirbaba-ripgrep bench/step2_regex.sh [corpus-file]
#
# Environment:
#   PRG           binary under test        (default: ./pirbaba-ripgrep)
#   RG            reference ripgrep binary (default: rg; "none" skips
#                                           the reference side entirely)
#   BENCH_FILE    corpus file to search    (default: generated temp
#                                           file; positional arg wins)
#   BENCH_LINES   generated corpus lines   (default: 100000)
#   BENCH_RUNS    timed runs per binary    (default: 10)
#   BENCH_WARMUP  warmup runs per binary   (default: 3)
#   KEEP          1 = keep generated corpus (path is printed)
#
# With a user-supplied corpus the patterns are not required to match:
# a pattern matching nothing on both sides is timed as a full scan.
# With the generated corpus every pattern except the no-match one is
# expected to match, and the no-match one is expected not to.
#
# Exit codes: 0 = bench completed, 1 = count/exit-code failure on at
# least one pattern, 2 = usage/setup error.

set -u

PRG=${PRG:-./pirbaba-ripgrep}
RG=${RG:-rg}
BENCH_LINES=${BENCH_LINES:-100000}
BENCH_RUNS=${BENCH_RUNS:-10}
BENCH_WARMUP=${BENCH_WARMUP:-3}
KEEP=${KEEP:-0}

case ${1:-} in
    -h|--help)
        awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
        exit 0
        ;;
    -*)
        echo "step2_regex: unknown option: $1" >&2
        echo "usage: step2_regex.sh [corpus-file]   (see --help)" >&2
        exit 2
        ;;
esac
if [ $# -gt 1 ]; then
    echo "step2_regex: too many arguments" >&2
    echo "usage: step2_regex.sh [corpus-file]   (see --help)" >&2
    exit 2
fi

for v in "$BENCH_LINES" "$BENCH_RUNS" "$BENCH_WARMUP"; do
    case $v in
        ''|*[!0-9]*)
            echo "step2_regex: BENCH_LINES/BENCH_RUNS/BENCH_WARMUP must be non-negative integers" >&2
            exit 2
            ;;
    esac
done
if [ "$BENCH_RUNS" -lt 1 ] || [ "$BENCH_LINES" -lt 1 ]; then
    echo "step2_regex: BENCH_RUNS and BENCH_LINES must be at least 1" >&2
    exit 2
fi
if [ ! -x "$PRG" ]; then
    echo "step2_regex: PRG is not executable: $PRG" >&2
    echo "build it first, or point PRG at the binary" >&2
    exit 2
fi

have_rg=0
if [ "$RG" != "none" ] && command -v "$RG" >/dev/null 2>&1; then
    have_rg=1
fi

tmpdir=$(mktemp -d) || { echo "step2_regex: mktemp failed" >&2; exit 2; }
cleanup() {
    if [ "$KEEP" != "1" ]; then
        rm -rf "$tmpdir"
    fi
}
trap cleanup EXIT INT TERM

# --- corpus -------------------------------------------------------------
# Deterministic mix: every pattern below matches a known slice of the
# lines, the rest is filler (including near-misses such as "concatenate"
# for \bcat\b and single-a runs for a{2,3}b) the engine must reject.
generated=0
corpus=${1:-${BENCH_FILE:-}}
if [ -z "$corpus" ]; then
    generated=1
    corpus="$tmpdir/corpus.txt"
    awk -v n="$BENCH_LINES" 'BEGIN {
        for (i = 1; i <= n; i++) {
            r = i % 10
            if      (r == 0) printf "line %d xneedle%d the quick brown fox %d jumps\n", i, i, i
            else if (r == 1) printf "start of record %d payload abc123 end\n", i
            else if (r == 2) printf "foo bar foobar foofoo barfoo %d baz qux\n", i
            else if (r == 3) printf "Hello %d\n", i
            else if (r == 4) printf "date 2026-12-%02d time 12:34:56 id %d\n", (i % 28) + 1, i
            else if (r == 5) printf "aaabbbc aac abc aaaab concatenate scatter cat %d\n", i
            else if (r == 6) printf "user%d@example.com admin_%d@test.org lorem ipsum %d\n", i, i, i
            else if (r == 7) printf "THE QUICK BROWN FOX %d JUMPS OVER THE LAZY DOG\n", i
            else if (r == 8) printf "mixed Case Text needle %d haystack %d numb3rs inside\n", i, i
            else             printf "zzzz yyyy colour color %d vvvv uuuu aaaaab\n", i
        }
    }' >"$corpus" || { echo "step2_regex: corpus generation failed" >&2; exit 2; }
elif [ ! -f "$corpus" ]; then
    echo "step2_regex: corpus file not found: $corpus" >&2
    exit 2
fi

corpus_bytes=$(wc -c <"$corpus" | tr -d ' ')
corpus_lines=$(wc -l <"$corpus" | tr -d ' ')

echo "pirbaba-ripgrep Step 2 regex bench (prg vs rg)"
echo "  prg    : $PRG"
if [ "$have_rg" -eq 1 ]; then
    echo "  rg     : $RG"
else
    echo "  rg     : not available or RG=none (counts unverified, ratio n/a)"
fi
echo "  corpus : $corpus ($corpus_lines lines, $corpus_bytes bytes)"
echo "  runs   : $BENCH_RUNS timed + $BENCH_WARMUP warmup per binary per pattern, interleaved"
echo "  ratio  : median(prg) / median(rg); >1.00 prg slower, <1.00 prg faster"
echo
printf '%-20s %-26s %8s %12s %12s %8s\n' \
    "pattern-case" "pattern" "matches" "prg-med-ms" "rg-med-ms" "ratio"

# now_ns: nanoseconds since epoch; falls back to whole seconds where
# date has no %N (then sub-second runs read coarsely -- the ratio of
# two coarse numbers is still labelled by the same clock for both).
now_ns() {
    _t=$(date +%s%N 2>/dev/null)
    case $_t in
        ''|*[!0-9]*) echo $(( $(date +%s) * 1000000000 )) ;;
        *)           echo "$_t" ;;
    esac
}

# run_once <prg|rg>: run $cur_pattern on $corpus, stdout to $tmpdir/out.
# Sets _code (exit status) and _count (matching lines).
run_once() {
    if [ "$1" = "rg" ]; then
        "$RG" --no-config --no-heading --no-line-number \
            -e "$cur_pattern" -- "$corpus" \
            >"$tmpdir/out" 2>"$tmpdir/err"
    else
        "$PRG" "$cur_pattern" "$corpus" \
            >"$tmpdir/out" 2>"$tmpdir/err"
    fi
    _code=$?
    _count=$(wc -l <"$tmpdir/out" | tr -d ' ')
}

# time_once <prg|rg>: one timed run, output discarded.
# Sets _elapsed (ns) and _code.
time_once() {
    _start=$(now_ns)
    if [ "$1" = "rg" ]; then
        "$RG" --no-config --no-heading --no-line-number \
            -e "$cur_pattern" -- "$corpus" >/dev/null 2>&1
    else
        "$PRG" "$cur_pattern" "$corpus" >/dev/null 2>&1
    fi
    _code=$?
    _end=$(now_ns)
    _elapsed=$(( _end - _start ))
    [ "$_elapsed" -lt 0 ] && _elapsed=0
}

# median_of <space-separated ns list>: median in ns (mean of the two
# middle values for an even count).
median_of() {
    # shellcheck disable=SC2086 # word splitting of the list is intended
    printf '%s\n' $1 | sort -n | awk '
        { a[NR] = $1 }
        END {
            if (NR % 2) print a[(NR + 1) / 2]
            else printf "%.0f\n", (a[NR / 2] + a[NR / 2 + 1]) / 2
        }'
}

fmt_ms() {
    awk -v ns="$1" 'BEGIN { printf "%.2f", ns / 1000000 }'
}

fail=0
cur_pattern=

# bench_pattern <label> <pattern> [nomatch]
# "nomatch" marks the pattern expected to match nothing in the
# generated corpus; with a user corpus every pattern is "any".
bench_pattern() {
    label=$1
    cur_pattern=$2
    expect=match
    [ "${3:-}" = "nomatch" ] && expect=nomatch
    [ "$generated" -eq 0 ] && expect=any

    # --- correctness gate: counts and exit codes must agree -----------
    run_once prg
    prg_code=$_code
    count=$_count
    if [ "$prg_code" -gt 1 ]; then
        echo "FAIL $label: prg exited $prg_code on '$cur_pattern'"
        sed 's/^/    /' "$tmpdir/err" >&2
        fail=1
        return
    fi
    if [ "$expect" = "match" ] && [ "$count" -eq 0 ]; then
        echo "FAIL $label: pattern '$cur_pattern' matched 0 lines, expected some"
        fail=1
        return
    fi
    if [ "$expect" = "nomatch" ] && [ "$count" -ne 0 ]; then
        echo "FAIL $label: pattern '$cur_pattern' matched $count lines, expected none"
        fail=1
        return
    fi
    want_code=0
    [ "$count" -eq 0 ] && want_code=1
    if [ "$prg_code" -ne "$want_code" ]; then
        echo "FAIL $label: prg exit $prg_code with $count matches, expected $want_code"
        fail=1
        return
    fi

    if [ "$have_rg" -eq 1 ]; then
        run_once rg
        if [ "$_code" -ne "$want_code" ] || [ "$_count" != "$count" ]; then
            echo "FAIL $label: pattern '$cur_pattern' prg matched $count (exit $prg_code), rg matched $_count (exit $_code); not timed"
            fail=1
            return
        fi
    fi

    # --- warmup, interleaved ------------------------------------------
    i=0
    while [ "$i" -lt "$BENCH_WARMUP" ]; do
        time_once prg
        if [ "$_code" -ne "$want_code" ]; then
            echo "FAIL $label: prg warmup exited $_code, expected $want_code"
            fail=1
            return
        fi
        if [ "$have_rg" -eq 1 ]; then
            time_once rg
            if [ "$_code" -ne "$want_code" ]; then
                echo "FAIL $label: rg warmup exited $_code, expected $want_code"
                fail=1
                return
            fi
        fi
        i=$((i + 1))
    done

    # --- timed runs, interleaved AB / BA -------------------------------
    prg_times=
    rg_times=
    i=0
    while [ "$i" -lt "$BENCH_RUNS" ]; do
        if [ $((i % 2)) -eq 0 ] || [ "$have_rg" -eq 0 ]; then
            time_once prg
            [ "$_code" -ne "$want_code" ] && { echo "FAIL $label: prg timed run exited $_code"; fail=1; return; }
            prg_times="$prg_times $_elapsed"
            if [ "$have_rg" -eq 1 ]; then
                time_once rg
                [ "$_code" -ne "$want_code" ] && { echo "FAIL $label: rg timed run exited $_code"; fail=1; return; }
                rg_times="$rg_times $_elapsed"
            fi
        else
            time_once rg
            [ "$_code" -ne "$want_code" ] && { echo "FAIL $label: rg timed run exited $_code"; fail=1; return; }
            rg_times="$rg_times $_elapsed"
            time_once prg
            [ "$_code" -ne "$want_code" ] && { echo "FAIL $label: prg timed run exited $_code"; fail=1; return; }
            prg_times="$prg_times $_elapsed"
        fi
        i=$((i + 1))
    done

    prg_med=$(median_of "$prg_times")
    prg_ms=$(fmt_ms "$prg_med")
    if [ "$have_rg" -eq 1 ]; then
        rg_med=$(median_of "$rg_times")
        rg_ms=$(fmt_ms "$rg_med")
        if [ "$rg_med" -gt 0 ]; then
            ratio=$(awk -v p="$prg_med" -v r="$rg_med" \
                'BEGIN { printf "%.2fx", p / r }')
        else
            ratio="n/a"
        fi
    else
        rg_ms="n/a"
        ratio="n/a"
    fi
    printf '%-20s %-26s %8s %12s %12s %8s\n' \
        "$label" "'$cur_pattern'" "$count" "$prg_ms" "$rg_ms" "$ratio"
}

# One pattern per Step 2 feature; all but the last must match the
# generated corpus, and every count must equal rg's before timing.
bench_pattern "counted-range"    'a{2,3}b'
bench_pattern "counted-open"     '[0-9]{4,}'
bench_pattern "counted-exact"    '\d{4}-\d{2}-\d{2}'
bench_pattern "word-boundary"    '\bcat\b'
bench_pattern "non-boundary"     '\Bcat\B'
bench_pattern "noncap-alt-plus"  '(?:foo|bar)+'
bench_pattern "lazy-dot-star"    'a.*?b'
bench_pattern "greedy-dot-star"  'a.*b'
bench_pattern "word-class-email" '\w+@\w+\.com'
bench_pattern "negclass-counted" '[^0-9]{12,}'
bench_pattern "alternation-num"  '(needle|haystack|fox) [0-9]+'
bench_pattern "anchored-class"   '^[A-Z][a-z]+ [0-9]+$'
bench_pattern "no-match-scan"    'qzx{2}[0-9]{3}wv' nomatch

echo
if [ "$generated" -eq 1 ] && [ "$KEEP" = "1" ]; then
    echo "corpus kept at: $corpus"
fi
if [ "$fail" -ne 0 ]; then
    echo "step2_regex: FAILURES above (counts/exit codes); affected patterns were not timed"
    exit 1
fi
echo "step2_regex: done"
exit 0
