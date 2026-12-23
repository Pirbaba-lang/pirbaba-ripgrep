#!/bin/sh
# verify_step19.sh -- Step 19 gate: worker self clone+setup
# (parallel), capture merge zero-copy adopt + out_char capture
# fast path, dyn reserve 32768 -> 24576.
# Usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step19.sh
set -u
unset RIPGREP_CONFIG_PATH
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step19.XXXXXX") || { echo "VERIFY STEP19 0/1"; exit 1; }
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
        echo "PASS verify_step19/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step19/$_name: exit $_code (want $_want)"
        echo "--- expected ---"; cat "$tmp/exp"
        echo "--- actual ---"; cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}
# -j4 output -j1-r byte-identical kina (stdout+exit, stderr faka).
ident() {
    _name=$1; shift
    "$PRG" -j 1 "$@" >"$tmp/j1.out" 2>"$tmp/j1.err" </dev/null; _a=$?
    "$PRG" -j 4 "$@" >"$tmp/j4.out" 2>"$tmp/j4.err" </dev/null; _b=$?
    if [ "$_a" -eq "$_b" ] && cmp -s "$tmp/j1.out" "$tmp/j4.out" && [ ! -s "$tmp/j4.err" ]; then
        echo "PASS verify_step19/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step19/$_name: j1=$_a j4=$_b"
        cmp "$tmp/j1.out" "$tmp/j4.out" || true
        cat "$tmp/j4.err"
        fail=$((fail + 1))
    fi
}
check version 0 'pirbaba-ripgrep 0.23.0 (Step 23)\n' --version

# Boro capture: 40 file x 2000 needle line, proti chunk
# capture >> 32768 adopt threshold.
mkdir -p many
i=1
while [ "$i" -le 40 ]; do
    awk -v f="$i" 'BEGIN { for (n = 1; n <= 2000; n++)
        printf "file %d line %d needle haystack filler text\n", f, n }' >"many/f$i.txt"
    i=$((i + 1))
done
ident parallel_large_capture needle many
ident parallel_line_numbers -n needle many
ident parallel_heading --heading needle many
ident parallel_context_sep -C 1 needle many
ident parallel_stats --stats needle many
ident parallel_word_regex --count-matches '\w+' many
ident parallel_pcre2 -P 'needl(?=e)' many
# Capture size pin: identity faka holeo pass na.
"$PRG" -j 4 needle many >out.txt 2>err.txt </dev/null; _code=$?
_lines=$(wc -l <out.txt)
if [ "$_code" -eq 0 ] && [ "$_lines" -eq 80000 ] && [ ! -s err.txt ]; then
    echo "PASS verify_step19/parallel_line_count"; pass=$((pass + 1))
else
    echo "FAIL verify_step19/parallel_line_count: exit $_code lines=$_lines"
    fail=$((fail + 1))
fi
# Race stress: eki -j8 bar bar, output sthir.
"$PRG" -j 1 needle many >j1.out 2>/dev/null </dev/null
_ok=1; i=1
while [ "$i" -le 5 ]; do
    "$PRG" -j 8 needle many >j8.out 2>err.txt </dev/null || _ok=0
    cmp -s j1.out j8.out || _ok=0
    [ -s err.txt ] && _ok=0
    i=$((i + 1))
done
if [ "$_ok" -eq 1 ]; then
    echo "PASS verify_step19/parallel_race_stress"; pass=$((pass + 1))
else
    echo "FAIL verify_step19/parallel_race_stress"; fail=$((fail + 1))
fi

# Stdin age print hole prothom chunk-eo separator (264 coupling).
printf 'stdin needle\n' >stdin.txt
for _mode in heading context; do
    if [ "$_mode" = heading ]; then _flag=--heading; else _flag="-C 1"; fi
    # shellcheck disable=SC2086
    "$PRG" -j 1 $_flag needle - many <stdin.txt >j1.out 2>j1.err; _a=$?
    # shellcheck disable=SC2086
    "$PRG" -j 4 $_flag needle - many <stdin.txt >j4.out 2>j4.err; _b=$?
    if [ "$_a" -eq "$_b" ] && cmp -s j1.out j4.out && [ ! -s j4.err ]; then
        echo "PASS verify_step19/stdin_files_$_mode"; pass=$((pass + 1))
    else
        echo "FAIL verify_step19/stdin_files_$_mode: j1=$_a j4=$_b"
        cmp j1.out j4.out || true; cat j4.err; fail=$((fail + 1))
    fi
done
ident parallel_null_data_heading --null-data --heading needle many

# Dyn reserve 24576: 12000 distinct CJK (3-byte, chain 2 state)
# \w+ count exact. Cache 8192 entry-r beshi distinct, tai
# uninserted chain creation-o reserve-e dhore kina mapche.
awk 'BEGIN { for (r = 0; r < 3; r++) for (i = 0; i < 12000; i++) { cp = 19968 + i;
    printf "\\%03o\\%03o\\%03o ", 224 + int(cp / 4096),
        128 + int((cp % 4096) / 64), 128 + (cp % 64) }
    printf "\\n" }' >dyn.esc
printf '%b' "$(cat dyn.esc)" >dyn.txt
check dyn_distinct_cjk 0 'dyn.txt:36000\n' --count-matches '\w+' dyn.txt
# 6000 distinct SMP CJK Ext-B (4-byte, chain 3 state).
awk 'BEGIN { for (r = 0; r < 3; r++) for (i = 0; i < 6000; i++) { cp = 131072 + i;
    printf "\\%03o\\%03o\\%03o\\%03o ", 240 + int(cp / 262144),
        128 + int((cp % 262144) / 4096),
        128 + int((cp % 4096) / 64), 128 + (cp % 64) }
    printf "\\n" }' >dyn4.esc
printf '%b' "$(cat dyn4.esc)" >dyn4.txt
check dyn_distinct_smp 0 'dyn4.txt:18000\n' --count-matches '\w+' dyn4.txt
# Parallel-eo dyn clone: proti worker nijer prog clone.
ident parallel_dyn_word --count-matches '\w+' many dyn.txt dyn4.txt

total=$((pass + fail))
echo "VERIFY STEP19 $pass/$total"
[ "$fail" -eq 0 ]
