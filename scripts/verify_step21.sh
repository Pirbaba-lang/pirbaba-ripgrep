#!/bin/sh
# verify_step21.sh -- Step 21 gate: two-byte pair anchor,
# SWAR line-start back-scan, open+fstat per-file.
# Usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step21.sh
set -u
unset RIPGREP_CONFIG_PATH
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step21.XXXXXX") || { echo "VERIFY STEP21 0/1"; exit 1; }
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
        echo "PASS verify_step21/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step21/$_name: exit $_code (want $_want)"
        echo "--- expected ---"; cat "$tmp/exp"
        echo "--- actual ---"; cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}
check version 0 'pirbaba-ripgrep 0.27.0 (Step 27)\n' --version

# Pair anchor: d-bhora lomba line, asol needle shesh-e;
# pair pranto (word lane7) perono obosthan.
awk 'BEGIN { for (i = 0; i < 40; i++) printf "dddddddddd "; print "xx needle yy";
             for (i = 0; i < 40; i++) printf "dddddddddd "; print "no hit here";
             print "needle first" }' >a.txt
check pair_needle 0 'a.txt:dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd dddddddddd xx needle yy\na.txt:needle first\n' needle a.txt
check pair_fixed_count 0 'a.txt:2\n' -F -c needle a.txt
check pair_nomatch 1 '' -F needlx a.txt
printf 'dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl needle\n' >b.txt
check pair_dense 0 'b.txt:dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl dl needle\n' -F needle b.txt

# Back-scan: lomba line-e hit majhe/shesh-e, lineno thik.
awk 'BEGIN { for (i = 1; i <= 50; i++) { for (j = 0; j < 200; j++) printf "x";
             if (i == 25) printf " needle"; print "" } }' >c.txt
check backscan_lineno 0 "c.txt:25:$(awk 'BEGIN { for (j = 0; j < 200; j++) printf "x"; print " needle" }')\n" -n needle c.txt
check backscan_count 0 'c.txt:1\n' -c needle c.txt

# Per-file open+fstat: many small, explicit, missing, max-size,
# empty, no-trailing-newline, parallel identity.
mkdir -p many
i=1
while [ "$i" -le 40 ]; do
    printf 'line one\nneedle %s\nline three\n' "$i" >"many/f$i.txt"
    i=$((i + 1))
done
"$PRG" -j 1 needle many >j1.out 2>j1.err; a=$?
"$PRG" -j 4 needle many >j4.out 2>j4.err; b=$?
if [ "$a" -eq 0 ] && [ "$b" -eq 0 ] && cmp -s j1.out j4.out && [ "$(wc -l <j1.out)" -eq 40 ]; then
    echo "PASS verify_step21/many_parallel"; pass=$((pass + 1))
else
    echo "FAIL verify_step21/many_parallel: j1=$a j4=$b lines=$(wc -l <j1.out)"; fail=$((fail + 1))
fi
check explicit_file 0 'many/f7.txt:needle 7\n' needle many/f7.txt
printf '' >empty.txt
check empty_file 1 '' needle empty.txt
printf 'needle no newline' >nonl.txt
check no_newline 0 'nonl.txt:needle no newline\n' needle nonl.txt
check max_filesize_skip 1 '' --max-filesize 5 needle many/f7.txt
check max_filesize_ok 0 'many/f7.txt:needle 7\n' --max-filesize 1K needle many/f7.txt
"$PRG" needle missing.txt >m.out 2>m.err; a=$?
if [ "$a" -eq 2 ] && grep -q 'no such file' m.err; then
    echo "PASS verify_step21/missing_error"; pass=$((pass + 1))
else
    echo "FAIL verify_step21/missing_error: exit $a"; cat m.err; fail=$((fail + 1))
fi
ln -s many/f7.txt link.txt
check symlink_explicit 0 'link.txt:needle 7\n' needle link.txt

total=$((pass + fail))
echo "VERIFY STEP21 $pass/$total"
[ "$fail" -eq 0 ]
