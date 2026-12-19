#!/bin/sh
# 59_only_matching_n: -o together with -n prints only the matched text,
# one "path:lineno:match" line per match. Multiple matches on the same
# input line each get their own output line carrying that same lineno,
# in left-to-right order, and 'a+' is greedy (aaa is one match).
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Exit 0 on match, 1 on no match. Exact stdout and exit code are compared.
set -u

PRG=${PRG:-./pirbaba-ripgrep}
CASE=59_only_matching_n
fail=0

tmp=$(mktemp -d) || { echo "FAIL $CASE: cannot create temp dir"; exit 1; }
trap 'rm -rf "$tmp"' EXIT INT TERM

# check NAME EXPECTED_EXIT ACTUAL_EXIT  (compares $tmp/exp vs $tmp/out)
check() {
    if [ "$2" -ne "$3" ]; then
        echo "FAIL $CASE/$1: exit $3, expected $2"
        echo "--- expected stdout ---"
        cat "$tmp/exp"
        echo "--- actual stdout ---"
        cat "$tmp/out"
        echo "--- actual stderr ---"
        cat "$tmp/err"
        fail=1
    elif ! cmp -s "$tmp/exp" "$tmp/out"; then
        echo "FAIL $CASE/$1: stdout differs (expected vs actual):"
        diff -u "$tmp/exp" "$tmp/out" || true
        echo "--- actual stderr ---"
        cat "$tmp/err"
        fail=1
    else
        echo "ok $CASE/$1"
    fi
}

# Line 1 has two matches (aa, aaa), line 2 none, line 3 a single a,
# line 4 only uppercase A (no match: search is case-sensitive), and
# line 5 two matches (aaaa, aa). Linenos count from 1 and include the
# non-matching lines.
f="$tmp/data.txt"
printf '%s\n' \
    'baa caaa d' \
    'bbb ccc' \
    'a' \
    'AAAA' \
    'aaaa b aa' \
    >"$f"

"$PRG" -o -n 'a+' "$f" >"$tmp/out" 2>"$tmp/err"; code=$?
printf '%s:1:aa\n%s:1:aaa\n%s:3:a\n%s:5:aaaa\n%s:5:aa\n' \
    "$f" "$f" "$f" "$f" "$f" >"$tmp/exp"
check only_matching_with_line_numbers 0 "$code"

# Flag order does not matter: -n -o gives byte-identical output.
"$PRG" -n -o 'a+' "$f" >"$tmp/out" 2>"$tmp/err"; code=$?
check flag_order_reversed 0 "$code"

# Two-digit linenos are printed in full, not truncated or padded.
g="$tmp/many.txt"
: >"$g"
i=1
while [ "$i" -le 9 ]; do
    printf 'zzz\n' >>"$g"
    i=$((i + 1))
done
printf '%s\n' 'zaa z' 'aaa' >>"$g"

"$PRG" -o -n 'a+' "$g" >"$tmp/out" 2>"$tmp/err"; code=$?
printf '%s:10:aa\n%s:11:aaa\n' "$g" "$g" >"$tmp/exp"
check two_digit_lineno 0 "$code"

# Multiple files: each match carries its own path and numbering
# restarts at 1 for the second file.
h="$tmp/second.txt"
printf '%s\n' 'zzz' 'baab a' >"$h"

"$PRG" -o -n 'a+' "$f" "$h" >"$tmp/out" 2>"$tmp/err"; code=$?
printf '%s:1:aa\n%s:1:aaa\n%s:3:a\n%s:5:aaaa\n%s:5:aa\n%s:2:aa\n%s:2:a\n' \
    "$f" "$f" "$f" "$f" "$f" "$h" "$h" >"$tmp/exp"
check multiple_files 0 "$code"

# No match: empty stdout, exit 1.
printf '%s\n' 'bbb ccc' 'ddd' >"$tmp/nomatch.txt"
"$PRG" -o -n 'a+' "$tmp/nomatch.txt" >"$tmp/out" 2>"$tmp/err"; code=$?
: >"$tmp/exp"
check no_match 1 "$code"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
