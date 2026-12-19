#!/bin/sh
# Case 10: regex plus quantifier (one or more of the preceding atom).
# Run from repo root with PRG set to the pirbaba-ripgrep binary.
# 'a+b' must match aaab/aab/ab but NOT the bare 'b' line (that would be
# 'a*b' semantics) and must not be treated as a literal '+'.
# 'colou+r' must match colour/colouur but NOT color/colr.
# 'q+' must not match anything (exit 1, empty stdout).

PRG=${PRG:-./pirbaba-ripgrep}
CASE="10_regex_plus"

tmp_out=$(mktemp) || exit 1
tmp_exp=$(mktemp) || exit 1
trap 'rm -f "$tmp_out" "$tmp_exp"' EXIT INT TERM

fail() {
    echo "FAIL $CASE: $1"
    exit 1
}

# --- Check 1: 'a+b' with line numbers -------------------------------------
"$PRG" -n 'a+b' tests/corpus/regex.txt >"$tmp_out" 2>/dev/null
code=$?
[ "$code" -eq 0 ] || fail "'a+b' exit code $code, expected 0"

cat >"$tmp_exp" <<'EOF'
tests/corpus/regex.txt:1:abc123
tests/corpus/regex.txt:2:abc
tests/corpus/regex.txt:5:aaab
tests/corpus/regex.txt:6:aab
tests/corpus/regex.txt:7:ab
tests/corpus/regex.txt:25:123abc456
EOF

if ! cmp -s "$tmp_exp" "$tmp_out"; then
    echo "FAIL $CASE: 'a+b' stdout mismatch (expected vs actual):"
    diff "$tmp_exp" "$tmp_out" || true
    exit 1
fi

# --- Check 2: 'colou+r' without line numbers ------------------------------
"$PRG" 'colou+r' tests/corpus/regex.txt >"$tmp_out" 2>/dev/null
code=$?
[ "$code" -eq 0 ] || fail "'colou+r' exit code $code, expected 0"

cat >"$tmp_exp" <<'EOF'
tests/corpus/regex.txt:colour
tests/corpus/regex.txt:colouur
EOF

if ! cmp -s "$tmp_exp" "$tmp_out"; then
    echo "FAIL $CASE: 'colou+r' stdout mismatch (expected vs actual):"
    diff "$tmp_exp" "$tmp_out" || true
    exit 1
fi

# --- Check 3: 'q+' matches nothing ----------------------------------------
"$PRG" 'q+' tests/corpus/regex.txt >"$tmp_out" 2>/dev/null
code=$?
[ "$code" -eq 1 ] || fail "'q+' exit code $code, expected 1 (no match)"
[ ! -s "$tmp_out" ] || fail "'q+' stdout not empty on no match"

echo "PASS $CASE"
exit 0
