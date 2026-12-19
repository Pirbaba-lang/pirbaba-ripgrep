#!/bin/sh
# Case 39: counted repetition with min > max is an invalid regex.
# 'a{3,2}' must be rejected with exit code exactly 2 and empty stdout,
# even though the fixture contains both 'aaa' (which a bounds-swapping
# implementation would match) and the literal text 'a{3,2}' (which a
# literal-treating implementation would match).
# Run from repo root. Env: PRG = path to pirbaba-ripgrep binary.

CASE="39_counted_rep_bad"
PRG=${PRG:-./pirbaba-ripgrep}

tmp_in=$(mktemp) || exit 1
tmp_out=$(mktemp) || exit 1
trap 'rm -f "$tmp_in" "$tmp_out"' EXIT INT TERM

printf '%s\n' 'aaa' 'aa' 'a{3,2}' >"$tmp_in"

"$PRG" 'a{3,2}' "$tmp_in" >"$tmp_out" 2>/dev/null
code=$?

if [ "$code" -ne 2 ]; then
    echo "FAIL: $CASE (exit code: expected exactly 2, got $code)"
    exit 1
fi

if [ -s "$tmp_out" ]; then
    echo "FAIL: $CASE (stdout: expected empty, got:)"
    cat "$tmp_out"
    exit 1
fi

echo "PASS: $CASE"
exit 0
