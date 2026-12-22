#!/bin/sh
# verify_step14.sh -- Step 14 gate: SMP historic/modern word
# table (Unicode 15.0 Word, 300 ranges), incremental Pike
# frontier (live clist state, no candidate rescan), PCRE2
# PARTIAL_HARD frontier streaming (unbounded -U, lookahead/
# backref, geometric refill). SIMD blocked: released
# Pirbaba 0.12.0, 0.13 unreleased (R32).
# Usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step14.sh
# Last line: VERIFY STEP14 <passed>/<total>
set -u
unset RIPGREP_CONFIG_PATH
case "${1:-}" in
    -h|--help) echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step14.sh [PRG]"; exit 0 ;;
esac
if [ "$#" -gt 1 ]; then echo "verify_step14: too many arguments" >&2; exit 2; fi
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;
    */*) PRG="$(pwd)/$PRG" ;;
    *) ;;
esac
case "$PRG" in
    */*)
        if [ ! -f "$PRG" ] || [ ! -x "$PRG" ]; then
            echo "FAIL verify_step14: PRG binary not executable: $PRG" >&2
            echo "VERIFY STEP14 0/1"; exit 1
        fi ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_step14: PRG binary not found: $PRG" >&2
            echo "VERIFY STEP14 0/1"; exit 1
        fi ;;
esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step14.XXXXXX") || {
    echo "VERIFY STEP14 0/1"; exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

printf '%s\n' '𐀀𐀁' '𒀀𒀁' '𓀀𓀁' '𐤀𐤁' '𐰀𐰁' '𑀀𑀁' '𰀀𰀁' >"$tmp/smp.txt"
printf '%s\n' '𐀀cat' 'cat𐀀' 'cat' '𝄞cat𝄞' >"$tmp/neigh.txt"
awk 'BEGIN { print "needle7";
    s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<270000;i++) print s; print "needle9" }' >"$tmp/big.txt"
awk 'BEGIN { print "start";
    s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<12000;i++) print s; print "end";
    for (i=0;i<258000;i++) print s }' >"$tmp/bigspan.txt"
awk 'BEGIN { print "start";
    s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<270000;i++) print s; print "needle9" }' >"$tmp/bigdead.txt"
awk 'BEGIN { print "needle77";
    s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<270000;i++) print s; print "needle88" }' >"$tmp/bigback.txt"
for f in smp.txt neigh.txt big.txt bigspan.txt bigdead.txt bigback.txt; do
    if [ ! -s "$tmp/$f" ]; then
        echo "FAIL verify_step14: fixture missing/empty: $f" >&2
        echo "VERIFY STEP14 0/1"; exit 1
    fi
done
cd "$tmp" || exit 1
bigsize=$(wc -c <bigspan.txt | tr -d ' ')

pass=0
fail=0
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_step14/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step14/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat "$tmp/exp"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

check version 0 'pirbaba-ripgrep 0.15.1 (0.13.1 re-pin)\n' --version

# --- A: SMP word table ---------------------------------------
check smp_word 0 'smp.txt:1:𐀀𐀁\nsmp.txt:2:𒀀𒀁\nsmp.txt:3:𓀀𓀁\nsmp.txt:4:𐤀𐤁\nsmp.txt:5:𐰀𐰁\nsmp.txt:6:𑀀𑀁\nsmp.txt:7:𰀀𰀁\n' -H -n -o '\w+' smp.txt
check smp_neighbour 0 'neigh.txt:3:cat\nneigh.txt:4:𝄞cat𝄞\n' -H -n -w cat neigh.txt
check smp_symbol_nonword 0 'neigh.txt:1:𐀀cat\nneigh.txt:2:cat𐀀\nneigh.txt:3:cat\nneigh.txt:4:cat\n' -H -n -o '\w+' neigh.txt
check smp_word_boundary 0 'neigh.txt:3:cat\nneigh.txt:4:𝄞cat𝄞\n' -H -n '\bcat\b' neigh.txt

# --- B: incremental Pike frontier ----------------------------
check pike_frontier_output 0 'big.txt:1:needle7\nbig.txt:270002:needle9\n' -H -n -U 'needle[0-9]*' big.txt
check pike_frontier_span 0 'bigspan.txt:1\n' -U --count-matches '(?s)start.*end' bigspan.txt
check pike_frontier_alt 0 'bigspan.txt:1\n' -U --count-matches '(?s)start.*end|start' bigspan.txt
check pike_frontier_dead_then_live 0 'bigdead.txt:270002:needle9\n' -H -n -U '(?s)start.*end|needle[0-9]' bigdead.txt
check pike_frontier_stats 0 '1 matches\n1 matched lines\n1 files searched\n698000 bytes searched\n' -U -q --stats 'needle[0-9]*' big.txt

# --- C: PCRE2 PARTIAL_HARD frontier --------------------------
check pcre2_frontier_output 0 'big.txt:1:needle7\nbig.txt:270002:needle9\n' -H -n -U -P 'needle[0-9]*' big.txt
check pcre2_frontier_span 0 'bigspan.txt:1\n' -U -P --count-matches '(?s)start.*end' bigspan.txt
check pcre2_frontier_lookahead 0 'big.txt:1:needle\nbig.txt:270002:needle\n' -H -n -U -P -o 'needle(?=[0-9])' big.txt
check pcre2_frontier_backref 0 'bigback.txt:1:needle77\nbigback.txt:270002:needle88\n' -H -n -U -P '(needle)([0-9])\2' bigback.txt
check pcre2_frontier_dead_then_live 0 'bigdead.txt:270002:needle9\n' -H -n -U -P '(?s)start.*end|needle[0-9]' bigdead.txt
check pcre2_lookbehind_fallback 0 'big.txt:1:7\nbig.txt:270002:9\n' -H -n -U -P -o '(?<=needle)[0-9]' big.txt
check pcre2_lookbehind_fallback_stats 0 '2 matches\n2 matched lines\n1 files searched\n17280016 bytes searched\n' -U -P -q --stats '(?<=needle)[0-9]' big.txt
check pcre2_K_fallback 0 'big.txt:1:7\nbig.txt:270002:9\n' -H -n -U -P -o 'needle\K[0-9]' big.txt

# Streaming discriminator: -q match early in a >16MiB file
# must not read the whole file (mmap fallback reads all).
"$PRG" -U -P -q --stats '(?s)start.*?end' bigspan.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
_searched=$(awk '/bytes searched/ {print $1}' "$tmp/out")
if [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] && [ -n "$_searched" ] && [ "$_searched" -lt "$bigsize" ]; then
    echo "PASS verify_step14/pcre2_frontier_streaming_bytes ($_searched < $bigsize)"
    pass=$((pass + 1))
else
    echo "FAIL verify_step14/pcre2_frontier_streaming_bytes: exit $_code searched=$_searched size=$bigsize"
    cat "$tmp/out"; cat "$tmp/err"
    fail=$((fail + 1))
fi

total=$((pass + fail))
echo "VERIFY STEP14 $pass/$total"
[ "$fail" -eq 0 ]
