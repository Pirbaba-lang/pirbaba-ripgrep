#!/bin/sh
# 34_only_matching: -o prints only the matched text, one "path:match"
# line per match, including multiple matches on the same input line.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Exit 0 on match, 1 on no match. Exact stdout and exit code are compared.
set -u

PRG=${PRG:-./pirbaba-ripgrep}
CASE=34_only_matching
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

# Multiple matches per line: each match gets its own path:match line, in
# left-to-right order, and [0-9]+ is greedy (123 is one match, not 1/2/3).
# The line without digits contributes nothing.
f="$tmp/data.txt"
printf '%s\n' \
    'abc123def45ghi' \
    'no digits here' \
    '7 and 890 and 12' \
    'x0y' \
    '2026-12-20' \
    >"$f"

"$PRG" -o '[0-9]+' "$f" >"$tmp/out" 2>"$tmp/err"; code=$?
printf '%s:123\n%s:45\n%s:7\n%s:890\n%s:12\n%s:0\n%s:2026\n%s:12\n%s:20\n' \
    "$f" "$f" "$f" "$f" "$f" "$f" "$f" "$f" "$f" >"$tmp/exp"
check multiple_matches_per_line 0 "$code"

# No match: empty stdout, exit 1.
printf '%s\n' 'abc def' 'ghi' >"$tmp/nomatch.txt"
"$PRG" -o '[0-9]+' "$tmp/nomatch.txt" >"$tmp/out" 2>"$tmp/err"; code=$?
: >"$tmp/exp"
check no_match 1 "$code"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
