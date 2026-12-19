#!/bin/sh
# Case 02: literal nomatch exit1
# A literal pattern that occurs nowhere in the fixture must produce
# exactly empty stdout and exit code 1 (no-match), not 0 or 2.
# Run from repo root. Env: PRG = path to pirbaba-ripgrep binary.

CASE="02_literal_nomatch_exit1"
PRG=${PRG:-./pirbaba-ripgrep}
FIXTURE="tests/corpus/hello.txt"
PATTERN="zzz_no_match_qqq"

fail=0

# Expected stdout: empty (heredoc with no lines).
expected=$(cat <<'EOF'
EOF
)

# --- plain literal search, no match ---
actual=$("$PRG" "$PATTERN" "$FIXTURE" 2>/dev/null)
code=$?

if [ "$code" -ne 1 ]; then
    echo "FAIL: $CASE (exit code: expected 1, got $code)"
    fail=1
fi

if [ "$actual" != "$expected" ]; then
    echo "FAIL: $CASE (stdout: expected empty, got:)"
    printf '%s\n' "$actual"
    fail=1
fi

# --- same search with -n: still empty stdout, still exit 1 ---
actual=$("$PRG" -n "$PATTERN" "$FIXTURE" 2>/dev/null)
code=$?

if [ "$code" -ne 1 ]; then
    echo "FAIL: $CASE -n (exit code: expected 1, got $code)"
    fail=1
fi

if [ "$actual" != "$expected" ]; then
    echo "FAIL: $CASE -n (stdout: expected empty, got:)"
    printf '%s\n' "$actual"
    fail=1
fi

if [ "$fail" -eq 0 ]; then
    echo "PASS: $CASE"
    exit 0
else
    echo "FAIL: $CASE"
    exit 1
fi
