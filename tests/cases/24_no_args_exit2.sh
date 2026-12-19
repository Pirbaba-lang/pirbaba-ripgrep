#!/bin/sh
# Case 24: no args exit2
# Env: PRG = path to pirbaba-ripgrep binary, run from repo root.
# Invoking with no arguments is an error: exit code 2, no stdout
# (any usage/error message belongs on stderr).

case_name="24_no_args_exit2"

if [ -z "$PRG" ]; then
    echo "FAIL $case_name: PRG is not set"
    exit 1
fi

expected=$(cat <<'EOF'
EOF
)

actual=$("$PRG" 2>/dev/null)
code=$?

if [ "$code" -ne 2 ]; then
    echo "FAIL $case_name: expected exit code 2, got $code"
    echo "--- expected stdout ---"
    printf '%s\n' "$expected"
    echo "--- actual stdout ---"
    printf '%s\n' "$actual"
    exit 1
fi

if [ "$actual" != "$expected" ]; then
    echo "FAIL $case_name: stdout mismatch"
    echo "--- expected stdout ---"
    printf '%s\n' "$expected"
    echo "--- actual stdout ---"
    printf '%s\n' "$actual"
    exit 1
fi

echo "PASS $case_name"
exit 0
