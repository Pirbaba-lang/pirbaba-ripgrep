#!/bin/sh
# 53_long_line: a single ~200KB line with the needle at the very end
# must still match (no line-length truncation / buffer limit).
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Exit 0 on match, 1 on no match, 2 on error.

CASE=53_long_line
PRG=${PRG:-./pirbaba-ripgrep}
fail=0

tmp=$(mktemp -d) || { echo "FAIL $CASE: cannot create temp dir"; exit 1; }
trap 'rm -rf "$tmp"' EXIT INT TERM

file="$tmp/long.txt"

# One line: 200 * 1024 = 204800 filler bytes, then "needle" at the end.
awk 'BEGIN {
    chunk = ""
    for (i = 0; i < 1024; i++) chunk = chunk "x"
    for (i = 0; i < 200; i++) printf "%s", chunk
    printf "needle\n"
}' >"$file" || { echo "FAIL $CASE: cannot generate fixture"; exit 1; }

# Plain match: exit 0 and stdout is exactly "path:<the whole line>".
# Compared with cmp so a failure never dumps 200KB into the log.
{ printf '%s:' "$file"; cat "$file"; } >"$tmp/want"
"$PRG" needle "$file" >"$tmp/got" 2>"$tmp/err" </dev/null
code=$?
if [ "$code" -ne 0 ] || ! cmp -s "$tmp/want" "$tmp/got"; then
    fail=1
    echo "FAIL $CASE: long line match"
    echo "  want exit 0, got exit $code"
    echo "  want stdout bytes: $(wc -c <"$tmp/want")"
    echo "  got  stdout bytes: $(wc -c <"$tmp/got")"
    echo "  --- actual stderr ---"
    cat "$tmp/err"
    echo "  --- end ---"
fi

# Count via -c: the one long line is one matching line.
printf '%s:1\n' "$file" >"$tmp/want"
"$PRG" -c needle "$file" >"$tmp/got" 2>"$tmp/err" </dev/null
code=$?
if [ "$code" -ne 0 ] || ! cmp -s "$tmp/want" "$tmp/got"; then
    fail=1
    echo "FAIL $CASE: long line count"
    echo "  want exit 0, got exit $code"
    echo "  --- expected stdout ---"
    cat "$tmp/want"
    echo "  --- actual stdout ---"
    cat "$tmp/got"
    echo "  --- actual stderr ---"
    cat "$tmp/err"
    echo "  --- end ---"
fi

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
fi
echo "FAIL $CASE"
exit 1
