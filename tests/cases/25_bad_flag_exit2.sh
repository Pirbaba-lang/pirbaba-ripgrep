#!/bin/sh
# Case 25: bad flag exit2
# An unknown flag is a usage error: exactly empty stdout and exit
# code 2, even though the pattern would match in the fixture.
# (Diagnostics, if any, belong on stderr and are not compared.)
# Run from repo root. Env: PRG = path to pirbaba-ripgrep binary.

CASE="25_bad_flag_exit2"
PRG=${PRG:-./pirbaba-ripgrep}
FIXTURE="tests/corpus/hello.txt"
PATTERN="hello"

fail=0

# Expected stdout: empty (heredoc with no lines).
expected=$(cat <<'EOF'
EOF
)

# --- unknown long flag before an otherwise valid search ---
actual=$("$PRG" --bad-flag "$PATTERN" "$FIXTURE" 2>/dev/null)
code=$?

if [ "$code" -ne 2 ]; then
    echo "FAIL: $CASE (exit code: expected 2, got $code)"
    fail=1
fi

if [ "$actual" != "$expected" ]; then
    echo "FAIL: $CASE (stdout: expected empty, got:)"
    printf '%s\n' "$actual"
    fail=1
fi

# --- another unknown long flag, also exit 2 with empty stdout ---
actual=$("$PRG" --definitely-unknown-flag "$PATTERN" "$FIXTURE" 2>/dev/null)
code=$?

if [ "$code" -ne 2 ]; then
    echo "FAIL: $CASE --definitely-unknown-flag (exit code: expected 2, got $code)"
    fail=1
fi

if [ "$actual" != "$expected" ]; then
    echo "FAIL: $CASE --definitely-unknown-flag (stdout: expected empty, got:)"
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
