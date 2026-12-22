#!/bin/sh
# verify_step18.sh -- Step 18 gate: aa per-match taint
# exemption + queue drain batching, bytes-aware auto spawn,
# AST lazy-grow + prog shrink-copy.
# Usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step18.sh
set -u
unset RIPGREP_CONFIG_PATH
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step18.XXXXXX") || { echo "VERIFY STEP18 0/1"; exit 1; }
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
cd "$tmp" || exit 1
pass=0; fail=0
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_step18/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step18/$_name: exit $_code (want $_want)"
        echo "--- expected ---"; cat "$tmp/exp"
        echo "--- actual ---"; cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}
check version 0 'pirbaba-ripgrep 0.18.0 (Step 18)\n' --version

# aa boro corpus: 270k line x a^63, 32 match/line = 8640000.
# Step 17-e timeout 120-te sesh hoy ni (taint rescan);
# timeout 60 discriminator.
awk 'BEGIN { s=""; for (i=0;i<63;i++) s=s "a";
    for (i=0;i<270000;i++) print s }' >bigaa.txt
timeout 60 "$PRG" -U --count-matches 'a+b|aa|a' bigaa.txt </dev/null >out.txt 2>err.txt
_code=$?
if [ "$_code" -eq 0 ] && [ "$(cat out.txt)" = "bigaa.txt:8640000" ] && [ ! -s err.txt ]; then
    echo "PASS verify_step18/aa_batch_linear"; pass=$((pass + 1))
else
    echo "FAIL verify_step18/aa_batch_linear: exit $_code out=$(cat out.txt) err=$(cat err.txt)"
    fail=$((fail + 1))
fi
# Batch chara path (-o) o sothik: taint exemption correctness.
awk 'BEGIN { print "aaa"; s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<270000;i++) print s }' >bigaaa.txt
check aa_tail_o 0 'aa\na\n' -U --no-filename -o 'a+b|aa|a' bigaaa.txt
awk 'BEGIN { print "aaade"; s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<270000;i++) print s }' >bigtaint.txt
check taint_regression 0 'aa\nade\n' -U --no-filename -o -m 2 '^aa|a*de|ad|a' bigtaint.txt
check batch_count_taint 0 'bigtaint.txt:2\n' -U --count-matches '^aa|a*de|ad|a' bigtaint.txt

# AST lazy-grow acceptance: boro repeat, nested repeat.
awk 'BEGIN { s=""; for (i=0;i<255;i++) s=s "a"; print s }' >a255.txt
check ast_grow_255 0 'a255.txt:1\n' --count-matches 'a{255}' a255.txt
awk 'BEGIN { s=""; for (i=0;i<200;i++) s=s "ab"; print s }' >ab200.txt
check ast_grow_nested 0 'ab200.txt:1\n' --count-matches '(ab){200}' ab200.txt
# Prog shrink op25 dyn reserve: \w chain + parallel clone.
printf 'hello world\nfoo bar baz\n' >words.txt
check prog_shrink_word 0 'words.txt:5\n' --count-matches '\w+' words.txt
mkdir -p many
i=1; while [ "$i" -le 40 ]; do printf 'hello world %s\n' "$i" >"many/f$i.txt"; i=$((i + 1)); done
"$PRG" -j 4 --count-matches '\w+' many >out.txt 2>err.txt </dev/null
_code=$?
_total=$(awk -F: '{s += $2} END {print s}' out.txt)
if [ "$_code" -eq 0 ] && [ "$_total" = "120" ] && [ ! -s err.txt ]; then
    echo "PASS verify_step18/prog_shrink_clone_parallel"; pass=$((pass + 1))
else
    echo "FAIL verify_step18/prog_shrink_clone_parallel: exit $_code total=$_total"; cat err.txt
    fail=$((fail + 1))
fi
# Bytes-aware auto: output -j1-r soman, chhoto ar boro duitotei.
"$PRG" needle many >auto.txt 2>/dev/null </dev/null; _a=$?
"$PRG" -j 1 needle many >j1.txt 2>/dev/null </dev/null; _b=$?
if [ "$_a" -eq 1 ] && [ "$_b" -eq 1 ] && cmp -s auto.txt j1.txt; then
    echo "PASS verify_step18/auto_small_identity"; pass=$((pass + 1))
else
    echo "FAIL verify_step18/auto_small_identity: auto=$_a j1=$_b"; fail=$((fail + 1))
fi
awk 'BEGIN { for (i=0;i<200000;i++) print "needle line", i }' >big1.txt
cp big1.txt big2.txt; cp big1.txt big3.txt; cp big1.txt big4.txt
cp big1.txt big5.txt; cp big1.txt big6.txt; cp big1.txt big7.txt; cp big1.txt big8.txt
"$PRG" --count-matches needle big1.txt big2.txt big3.txt big4.txt big5.txt big6.txt big7.txt big8.txt >auto.txt 2>err.txt </dev/null; _a=$?
"$PRG" -j 1 --count-matches needle big1.txt big2.txt big3.txt big4.txt big5.txt big6.txt big7.txt big8.txt >j1.txt 2>/dev/null </dev/null; _b=$?
if [ "$_a" -eq 0 ] && [ "$_b" -eq 0 ] && cmp -s auto.txt j1.txt && [ ! -s err.txt ]; then
    echo "PASS verify_step18/auto_large_identity"; pass=$((pass + 1))
else
    echo "FAIL verify_step18/auto_large_identity: auto=$_a j1=$_b"; cat err.txt; fail=$((fail + 1))
fi

total=$((pass + fail))
echo "VERIFY STEP18 $pass/$total"
[ "$fail" -eq 0 ]
