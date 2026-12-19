#!/bin/sh
# 60_huge_file: a ~20MB file with the needle only near the very end
# must be scanned to completion (no early stop, truncation or hang)
# and -c must report the exact matching-line count.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Exit 0 on match, 1 on no match, 2 on error.

CASE=60_huge_file
PRG=${PRG:-./pirbaba-ripgrep}
fail=0

tmp=$(mktemp -d) || { echo "FAIL $CASE: cannot create temp dir"; exit 1; }
trap 'rm -rf "$tmp"' EXIT INT TERM

file="$tmp/huge.txt"

# 360000 lines of exactly 56 bytes each (55 chars + newline) =
# 20160000 bytes (~20MB). "hugeneedle" occurs on exactly three
# lines, all near the end (359990, 359995, 359999), so a scan that
# stops early, truncates the file or miscounts cannot report 3.
# Filler text never contains the needle.
awk 'BEGIN {
    for (i = 1; i <= 360000; i++) {
        if (i == 359990 || i == 359995 || i == 359999)
            printf "hugeneedle near end %06d abcdefghijklmnopqrstuvwxyz01\n", i
        else
            printf "filler line %06d abcdefghijklmnopqrstuvwxyz0123456789\n", i
    }
}' >"$file" || { echo "FAIL $CASE: cannot generate fixture"; exit 1; }

# Guard the fixture itself: it really is ~20MB before searching it.
size=$(wc -c <"$file")
size=$(printf '%s' "$size" | tr -d '[:space:]')
if [ "$size" -lt 19000000 ] || [ "$size" -gt 21000000 ]; then
    echo "FAIL $CASE: fixture is $size bytes, want ~20MB"
    exit 1
fi

# Count via -c: exactly the three needle lines near the end.
# Timeout guard (where available) so a hang on the huge file fails
# this case instead of stalling the whole suite.
printf '%s:3\n' "$file" >"$tmp/want"
if command -v timeout >/dev/null 2>&1; then
    timeout 120 "$PRG" -c hugeneedle "$file" >"$tmp/got" 2>"$tmp/err" </dev/null
else
    "$PRG" -c hugeneedle "$file" >"$tmp/got" 2>"$tmp/err" </dev/null
fi
code=$?
if [ "$code" -eq 124 ]; then
    fail=1
    echo "FAIL $CASE: search did not complete within 120s on $size-byte file"
elif [ "$code" -ne 0 ] || ! cmp -s "$tmp/want" "$tmp/got"; then
    fail=1
    echo "FAIL $CASE: huge file count"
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
