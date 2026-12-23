#!/bin/sh
# verify_step16.sh -- Step 16 gate: BMP word table close
# (Unicode 15.0 Word exact in BMP, 7 ranges / 662 cps added),
# R30 classic SWAR mask + multiply count, R31 full-facade
# prebuilt entry (consumer proof in verify_prlib.sh), tagged
# multi-start Pike frontier, SIMD threshold tune.
# Usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step16.sh
# Last line: VERIFY STEP16 <passed>/<total>
set -u
unset RIPGREP_CONFIG_PATH
case "${1:-}" in
    -h|--help) echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step16.sh [PRG]"; exit 0 ;;
esac
if [ "$#" -gt 1 ]; then echo "verify_step16: too many arguments" >&2; exit 2; fi
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;
    */*) PRG="$(pwd)/$PRG" ;;
    *) ;;
esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step16.XXXXXX") || {
    echo "VERIFY STEP16 0/1"; exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

printf '%s\n' 'ᢰᢰ' 'ⸯⸯ' 'ﭐﭐ' 'ﷰﷰ' >"$tmp/bmp.txt"
printf '%s\n' 'ᢰcat' 'catᢰ' 'cat' '«cat»' >"$tmp/neigh.txt"
cd "$tmp" || exit 1

pass=0
fail=0
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_step16/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step16/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat "$tmp/exp"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

check version 0 'pirbaba-ripgrep 0.21.0 (Step 21)\n' --version
check bmp_word 0 'bmp.txt:1:ᢰᢰ\nbmp.txt:2:ⸯⸯ\nbmp.txt:3:ﭐﭐ\nbmp.txt:4:ﷰﷰ\n' -H -n -o '\w+' bmp.txt
check bmp_neighbour 0 'neigh.txt:3:cat\nneigh.txt:4:«cat»\n' -H -n -w cat neigh.txt

# --- tagged multi-start Pike frontier (streaming >=16MiB) ---
awk 'BEGIN { s=""; for (i=0;i<63;i++) s=s "a";
    for (i=0;i<270000;i++) print s }' >"$tmp/biga.txt"
awk 'BEGIN { print "aaab"; s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<270000;i++) print s }' >"$tmp/bigleft.txt"
# a+b on a^17MiB: anchored rescan quadratic, tagged Pike linear.
# timeout 30 discriminator: exit 1 (no match), not 124.
timeout 30 "$PRG" -U -q 'a+b' "$tmp/biga.txt" </dev/null
_code=$?
if [ "$_code" -eq 1 ]; then
    echo "PASS verify_step16/pike_dead_linear"; pass=$((pass + 1))
else
    echo "FAIL verify_step16/pike_dead_linear: exit $_code (want 1)"
    fail=$((fail + 1))
fi
check pike_leftmost_longest 0 'aaab\n' -U --no-filename -o 'a+b|a' bigleft.txt
check pike_leftmost_first 0 'a\na\na\n' -U --no-filename -o 'a|a+b' bigleft.txt

total=$((pass + fail))
echo "VERIFY STEP16 $pass/$total"
[ "$fail" -eq 0 ]
