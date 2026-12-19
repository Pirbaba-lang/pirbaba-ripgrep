#!/bin/sh
# Case 38: counted repetition {min,max}, {min,} and {exact}.
# Run from repo root. Env: PRG = path to pirbaba-ripgrep binary.
# Matching is unanchored (substring), as in ripgrep: 'aaaab' matches
# 'a{2,3}b' via its last three a's, and 'aaaa' matches 'a{3}'.
# The literal line 'a{2,3}b' must never match: braces are regex
# syntax here, not literal text, and it holds only one 'a' anyway.
# Fixture lines:
#   1:b  2:ab  3:aab  4:aaab  5:aaaab  6:aa  7:aaa  8:aaaa
#   9:a  10:baab  11:baaabx  12:a{2,3}b

CASE="38_counted_rep"
PRG=${PRG:-./pirbaba-ripgrep}

tmp_in=$(mktemp) || exit 1
tmp_out=$(mktemp) || exit 1
tmp_exp=$(mktemp) || exit 1
trap 'rm -f "$tmp_in" "$tmp_out" "$tmp_exp"' EXIT INT TERM

fail() {
    echo "FAIL: $CASE: $1"
    exit 1
}

printf '%s\n' \
    'b' \
    'ab' \
    'aab' \
    'aaab' \
    'aaaab' \
    'aa' \
    'aaa' \
    'aaaa' \
    'a' \
    'baab' \
    'baaabx' \
    'a{2,3}b' \
    >"$tmp_in"

# --- Check 1: 'a{2,3}b' needs 2-3 a's then b ---------------------------
# Matches lines 3 (2 a's), 4 (3 a's), 5 (substring: last 3 a's + b),
# 10 and 11 (embedded). Not line 2 (only 1 a before b), not lines
# 6-8 (no b), not line 12 (literal braces).
"$PRG" -n 'a{2,3}b' "$tmp_in" >"$tmp_out" 2>/dev/null
code=$?
[ "$code" -eq 0 ] || fail "'a{2,3}b' exit code $code, expected 0"

printf '%s\n' \
    "$tmp_in:3:aab" \
    "$tmp_in:4:aaab" \
    "$tmp_in:5:aaaab" \
    "$tmp_in:10:baab" \
    "$tmp_in:11:baaabx" \
    >"$tmp_exp"

if ! cmp -s "$tmp_exp" "$tmp_out"; then
    echo "FAIL: $CASE: 'a{2,3}b' stdout mismatch (expected vs actual):"
    diff "$tmp_exp" "$tmp_out" || true
    exit 1
fi

# --- Check 2: 'a{2,}' needs at least 2 a's, no upper bound ------------
# Matches every line holding a run of 2+ a's: 3, 4, 5, 6, 7, 8, 10, 11.
# Not line 2 or 9 (single a), not line 12 (single a before '{').
"$PRG" -n 'a{2,}' "$tmp_in" >"$tmp_out" 2>/dev/null
code=$?
[ "$code" -eq 0 ] || fail "'a{2,}' exit code $code, expected 0"

printf '%s\n' \
    "$tmp_in:3:aab" \
    "$tmp_in:4:aaab" \
    "$tmp_in:5:aaaab" \
    "$tmp_in:6:aa" \
    "$tmp_in:7:aaa" \
    "$tmp_in:8:aaaa" \
    "$tmp_in:10:baab" \
    "$tmp_in:11:baaabx" \
    >"$tmp_exp"

if ! cmp -s "$tmp_exp" "$tmp_out"; then
    echo "FAIL: $CASE: 'a{2,}' stdout mismatch (expected vs actual):"
    diff "$tmp_exp" "$tmp_out" || true
    exit 1
fi

# --- Check 3: 'a{3}' needs a run of exactly-3 as a substring ----------
# Matches lines 4, 5, 7, 8 (aaaa contains aaa) and 11.
# Not lines 3, 6, 10 (runs of only 2 a's), not line 12.
"$PRG" -n 'a{3}' "$tmp_in" >"$tmp_out" 2>/dev/null
code=$?
[ "$code" -eq 0 ] || fail "'a{3}' exit code $code, expected 0"

printf '%s\n' \
    "$tmp_in:4:aaab" \
    "$tmp_in:5:aaaab" \
    "$tmp_in:7:aaa" \
    "$tmp_in:8:aaaa" \
    "$tmp_in:11:baaabx" \
    >"$tmp_exp"

if ! cmp -s "$tmp_exp" "$tmp_out"; then
    echo "FAIL: $CASE: 'a{3}' stdout mismatch (expected vs actual):"
    diff "$tmp_exp" "$tmp_out" || true
    exit 1
fi

echo "PASS: $CASE"
exit 0
