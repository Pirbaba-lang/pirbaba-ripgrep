#!/bin/sh
# Case 26: missing file exit2
# Searching a file that does not exist is an error: exactly empty
# stdout and exit code 2 (not 0 for match, not 1 for no-match).
# Any diagnostic belongs on stderr, so stderr is discarded here.
# Run from repo root. Env: PRG = path to pirbaba-ripgrep binary.

CASE="26_missing_file_exit2"
PRG=${PRG:-./pirbaba-ripgrep}
MISSING="tests/corpus/does_not_exist_26.txt"
PATTERN="hello"

fail=0

# Expected stdout: empty (heredoc with no lines).
expected=$(cat <<'EOF'
EOF
)

# --- plain search of a missing file ---
actual=$("$PRG" "$PATTERN" "$MISSING" 2>/dev/null)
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

# --- same search with -n: still empty stdout, still exit 2 ---
actual=$("$PRG" -n "$PATTERN" "$MISSING" 2>/dev/null)
code=$?

if [ "$code" -ne 2 ]; then
    echo "FAIL: $CASE -n (exit code: expected 2, got $code)"
    fail=1
fi

if [ "$actual" != "$expected" ]; then
    echo "FAIL: $CASE -n (stdout: expected empty, got:)"
    printf '%s\n' "$actual"
    fail=1
fi

# --- missing file under a missing directory: also exit 2 ---
actual=$("$PRG" "$PATTERN" "tests/corpus/no_such_dir_26/no_such_file.txt" 2>/dev/null)
code=$?

if [ "$code" -ne 2 ]; then
    echo "FAIL: $CASE nested (exit code: expected 2, got $code)"
    fail=1
fi

if [ "$actual" != "$expected" ]; then
    echo "FAIL: $CASE nested (stdout: expected empty, got:)"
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
