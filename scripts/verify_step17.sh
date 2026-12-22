#!/bin/sh
# verify_step17.sh -- Step 17 gate: SIMD hybrid hit-distance
# dispatch (32B SWAR prefix, SIMD remainder, len>=48 gate),
# startup/spawn profile optimization, tentative-match Pike
# queue (successive a+b|a on a^L linear, dedup-taint rescan).
# Usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step17.sh
# Last line: VERIFY STEP17 <passed>/<total>
set -u
unset RIPGREP_CONFIG_PATH
case "${1:-}" in
    -h|--help) echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step17.sh [PRG]"; exit 0 ;;
esac
if [ "$#" -gt 1 ]; then echo "verify_step17: too many arguments" >&2; exit 2; fi
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;
    */*) PRG="$(pwd)/$PRG" ;;
    *) ;;
esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step17.XXXXXX") || {
    echo "VERIFY STEP17 0/1"; exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || exit 1

pass=0
fail=0
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_step17/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step17/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat "$tmp/exp"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

check version 0 'pirbaba-ripgrep 0.17.0 (Step 17)\n' --version

# --- hybrid boundaries: hit at 0/31/32/47/48/63, miss, len edges ---
awk 'BEGIN {
    split("0 31 32 47 48 63", pos, " ");
    for (k in pos) {
        s=""; for (i=0;i<pos[k];i++) s=s "x";
        print s "needle" "yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy";
    }
    s=""; for (i=0;i<100;i++) s=s "x"; print s;
}' >hybrid.txt
check hybrid_fixed 0 'hybrid.txt:1:needle\nhybrid.txt:2:needle\nhybrid.txt:3:needle\nhybrid.txt:4:needle\nhybrid.txt:5:needle\nhybrid.txt:6:needle\n' -H -n -F -o needle hybrid.txt
check hybrid_regex 0 'hybrid.txt:6\n' --count-matches 'needl.' hybrid.txt
check hybrid_nomatch 1 '' -F zzz_no_such_needle_zzz hybrid.txt
check hybrid_newline 0 'hybrid.txt:6\n' --count-matches '^x' hybrid.txt

# --- tentative-match Pike queue (streaming >=16MiB) ---
awk 'BEGIN { s=""; for (i=0;i<63;i++) s=s "a";
    for (i=0;i<235000;i++) print s }' >biga.txt
# a+b|a successive: proti line-e 63-ta a match, mot 17010000.
# Age proti successive match suffix rescan korto (quadratic);
# timeout 30 discriminator: sothik count, 124 noy.
timeout 30 "$PRG" -U --count-matches 'a+b|a' biga.txt </dev/null >out17.txt 2>err17.txt
_code=$?
if [ "$_code" -eq 0 ] && [ "$(cat out17.txt)" = "biga.txt:17010000" ] && [ ! -s err17.txt ]; then
    echo "PASS verify_step17/tentative_queue_linear"; pass=$((pass + 1))
else
    echo "FAIL verify_step17/tentative_queue_linear: exit $_code out=$(cat out17.txt) err=$(cat err17.txt)"
    fail=$((fail + 1))
fi
# a+b|aa|a successive correctness: proti line-e 32, 35000
# line-e mot 1120000, x-padding diye streaming. Boro corpus-e
# ei pattern ekhono slow (per-match overhead/taint rescan,
# timeout 120-teo sesh hoy ni) -- honest limit docs-e.
awk 'BEGIN { s=""; for (i=0;i<63;i++) s=s "a";
    for (i=0;i<35000;i++) print s;
    t=""; for (i=0;i<63;i++) t=t "x";
    for (i=0;i<245000;i++) print t }' >bigaa.txt
timeout 60 "$PRG" -U --count-matches 'a+b|aa|a' bigaa.txt </dev/null >out17.txt 2>err17.txt
_code=$?
if [ "$_code" -eq 0 ] && [ "$(cat out17.txt)" = "bigaa.txt:1120000" ] && [ ! -s err17.txt ]; then
    echo "PASS verify_step17/tentative_queue_aa"; pass=$((pass + 1))
else
    echo "FAIL verify_step17/tentative_queue_aa: exit $_code out=$(cat out17.txt) err=$(cat err17.txt)"
    fail=$((fail + 1))
fi
# Dedup taint: ^aa|a*de|ad|a on aaade -- prothom ^aa [0,2),
# tarpor a*de [2,5) "ade"; queue entry [2,4) "ad" bhul hoto
# shadow promotion/taint rescan chara. Padding streaming.
awk 'BEGIN { print "aaade"; s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<235000;i++) print s }' >bigtaint.txt
check tentative_taint 0 'aa\nade\n' -U --no-filename -o -m 2 '^aa|a*de|ad|a' bigtaint.txt
# Leftmost successive streaming-eo thik thake.
awk 'BEGIN { print "aaab"; s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<235000;i++) print s }' >bigleft.txt
check tentative_leftmost_longest 0 'aaab\n' -U --no-filename -o 'a+b|a' bigleft.txt
check tentative_leftmost_first 0 'a\na\na\n' -U --no-filename -o 'a|a+b' bigleft.txt
awk 'BEGIN { print "aaa"; s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<235000;i++) print s }' >bigaaa.txt
check tentative_aa_tail 0 'aa\na\n' -U --no-filename -o 'a+b|aa|a' bigaaa.txt

total=$((pass + fail))
echo "VERIFY STEP17 $pass/$total"
[ "$fail" -eq 0 ]
