#!/bin/sh
# aa_profile.sh -- Step 18 report-only profile discriminator.
set -u
PRG=${PRG:-./pirbaba-ripgrep}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
awk 'BEGIN { s=""; for (i=0;i<63;i++) s=s "a";
    for (i=0;i<35000;i++) print s;
    t=""; for (i=0;i<63;i++) t=t "x";
    for (i=0;i<245000;i++) print t }' >"$tmp/aa.txt"
run_case() {
    _label=$1; shift
    _s=$(date +%s%N)
    timeout 90 "$PRG" "$@" "$tmp/aa.txt" >"$tmp/out" 2>"$tmp/err" </dev/null
    _c=$?
    _e=$(date +%s%N)
    echo "aa_profile $_label ms=$(( (_e - _s) / 1000000 )) exit=$_c out=$(cat "$tmp/out")"
}
run_case aa_count -U --count-matches 'a+b|aa|a'
run_case a_count -U --count-matches 'a+b|a'
run_case aa_noaplus -U --count-matches 'aa|a'
run_case aaa_count -U --count-matches 'a+b|aaa|a'
run_case aa_lines -U -c 'a+b|aa|a'
run_case aplus_aa -U --count-matches 'a+b|aa'
run_case aa_aplus_order -U --count-matches 'aa|a+b|a'
run_case aplus_no_b -U --count-matches 'a+|aa|a'
awk 'BEGIN { s=""; for (i=0;i<7;i++) s=s "a";
    for (i=0;i<315000;i++) print s;
    t=""; for (i=0;i<63;i++) t=t "x";
    for (i=0;i<245000;i++) print t }' >"$tmp/aa7.txt"
_s=$(date +%s%N)
timeout 90 "$PRG" -U --count-matches 'a+b|aa|a' "$tmp/aa7.txt" >"$tmp/out" 2>"$tmp/err" </dev/null
_c=$?; _e=$(date +%s%N)
echo "aa_profile aa7_count ms=$(( (_e - _s) / 1000000 )) exit=$_c out=$(cat "$tmp/out")"
awk 'BEGIN { s=""; for (i=0;i<255;i++) s=s "a";
    for (i=0;i<8640;i++) print s;
    t=""; for (i=0;i<63;i++) t=t "x";
    for (i=0;i<245000;i++) print t }' >"$tmp/aa255.txt"
_s=$(date +%s%N)
timeout 90 "$PRG" -U --count-matches 'a+b|aa|a' "$tmp/aa255.txt" >"$tmp/out" 2>"$tmp/err" </dev/null
_c=$?; _e=$(date +%s%N)
echo "aa_profile aa255_count ms=$(( (_e - _s) / 1000000 )) exit=$_c out=$(cat "$tmp/out")"
