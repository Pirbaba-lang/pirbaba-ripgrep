#!/bin/sh
# profile_large.sh -- Step 20 large-corpus profile (report-only).
# -j1 large gap scan/print/walk konta, seta alada kore:
#   files      walk only
#   nomatch    pure prefilter scan, print 0
#   near_miss  candidate hit ache (needlz), print 0
#   count      scan + count, line print na
#   needle_j1  full scan + print
#   nofilename print path chara
#   pcre2_j1   PCRE2 sequential candidate cost
#   rg_j1      symmetric single-thread baseline
# Timing gate na; match-count bhul hole hard fail.
# Usage: PRG=./pirbaba-ripgrep sh bench/profile_large.sh [CORPUS]
set -u
PRG=${PRG:-./pirbaba-ripgrep}
CORPUS=${1:-/tmp/bench-large}
RUNS=${RUNS:-9}
if [ ! -d "$CORPUS" ]; then
    sh bench/gen_corpus.sh "$CORPUS" 1000 1000 100 >/dev/null
fi

# Count pin: large corpus-e needle 10000.
_n=$("$PRG" -j 1 --count-matches needle "$CORPUS" 2>/dev/null | awk -F: '{s += $NF} END {print s}')
if [ "$_n" != "10000" ]; then
    echo "profile_large FAIL count-matches needle=$_n (want 10000)"
    exit 1
fi
echo "profile_large count pin OK needle=10000 corpus=$CORPUS"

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
    echo "profile_large $_label median_ms=$_med runs:$RUNS times:$_times"
}

time_case files "$PRG" --files "$CORPUS"
time_case nomatch_j1 "$PRG" -j 1 zzz_no_such_needle_zzz "$CORPUS"
time_case near_miss_j1 "$PRG" -j 1 needlz "$CORPUS"
time_case count_j1 "$PRG" -j 1 -c needle "$CORPUS"
time_case needle_j1 "$PRG" -j 1 needle "$CORPUS"
time_case needle_nofilename_j1 "$PRG" -j 1 --no-filename needle "$CORPUS"
time_case regex_j1 "$PRG" -j 1 'needl.' "$CORPUS"
time_case first_set_j1 "$PRG" -j 1 'cat|dog|bird|fish' "$CORPUS"
time_case first_set_nomatch_j1 "$PRG" -j 1 'qqq|www|zzz' "$CORPUS"
time_case first_set_count_j1 "$PRG" -j 1 --count-matches 'cat|dog|bird|fish' "$CORPUS"
time_case first_set_span_j1 "$PRG" -j 1 -o 'cat|dog|bird|fish' "$CORPUS"
time_case first_set_complex_j1 "$PRG" -j 1 'cat.*|dog|bird|fish' "$CORPUS"
time_case first_set_complex_span_j1 "$PRG" -j 1 -o 'cat.*|dog|bird|fish' "$CORPUS"
time_case first_set_complex_count_j1 "$PRG" -j 1 --count-matches 'cat.*|dog|bird|fish' "$CORPUS"
time_case interval_j1 "$PRG" -j 1 '[a-z]{0,3}dog|cat|bird|fish' "$CORPUS"
time_case interval_pure_j1 "$PRG" -j 1 '[a-z]{0,3}dog|zzz' "$CORPUS"
# Step 27 discriminator: count=print chara, nomatch=candidate/VM
# print chara, dot=class chara eki interval, span=-o span poth.
time_case interval_count_j1 "$PRG" -j 1 -c '[a-z]{0,3}dog|cat|bird|fish' "$CORPUS"
time_case interval_nomatch_j1 "$PRG" -j 1 '[a-z]{0,3}dogzzz|catzzz|birdzzz|fishzzz' "$CORPUS"
time_case interval_dot_j1 "$PRG" -j 1 '.{0,3}dog|cat|bird|fish' "$CORPUS"
time_case interval_span_j1 "$PRG" -j 1 -o '[a-z]{0,3}dog|cat|bird|fish' "$CORPUS"
time_case interval_cm_j1 "$PRG" -j 1 --count-matches '[a-z]{0,3}dog|cat|bird|fish' "$CORPUS"
time_case runchoice_the_j1 "$PRG" -j 1 'the[a-z]{0,3}dog|cat|bird|fish' "$CORPUS"
time_case runchoice_needle_j1 "$PRG" -j 1 'needle.*haystack|cat|bird|fish' "$CORPUS"
time_case runchoice_needle_span_j1 "$PRG" -j 1 -o 'needle.*haystack|cat|bird|fish' "$CORPUS"
# Step 28: zero-VM interval/runchoice span + single-pattern.
time_case interval_single_span_j1 "$PRG" -j 1 -o '[a-z]{0,3}dog' "$CORPUS"
time_case interval_single_cm_j1 "$PRG" -j 1 --count-matches '[a-z]{0,3}dog' "$CORPUS"
time_case runchoice_the_span_j1 "$PRG" -j 1 -o 'the[a-z]{0,3}dog|cat|bird|fish' "$CORPUS"
time_case runchoice_the_cm_j1 "$PRG" -j 1 --count-matches 'the[a-z]{0,3}dog|cat|bird|fish' "$CORPUS"
time_case single_the_j1 "$PRG" -j 1 'the[a-z]{0,3}dog' "$CORPUS"
time_case single_the_span_j1 "$PRG" -j 1 -o 'the[a-z]{0,3}dog' "$CORPUS"
time_case pcre2_j1 "$PRG" -j 1 -P 'needl(?=e)' "$CORPUS"
time_case needle_auto "$PRG" needle "$CORPUS"
if command -v rg >/dev/null 2>&1; then
    time_case rg_needle_j1 rg -j 1 needle "$CORPUS"
    time_case rg_needle_default rg needle "$CORPUS"
    time_case rg_pcre2_j1 rg -j 1 -P 'needl(?=e)' "$CORPUS"
fi
