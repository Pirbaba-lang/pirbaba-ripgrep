#!/bin/sh
# Case 27: --help prints usage naming pirbaba-ripgrep to stdout, exit 0.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.

case_name="27_help"

if [ -z "$PRG" ]; then
    echo "FAIL $case_name: PRG is not set"
    exit 1
fi

tmp_out=$(mktemp) || { echo "FAIL $case_name: mktemp failed"; exit 1; }
tmp_err=$(mktemp) || { rm -f "$tmp_out"; echo "FAIL $case_name: mktemp failed"; exit 1; }
trap 'rm -f "$tmp_out" "$tmp_err"' EXIT INT TERM

"$PRG" --help >"$tmp_out" 2>"$tmp_err"
code=$?

if [ "$code" -ne 0 ]; then
    echo "FAIL $case_name: --help exit code $code, expected 0"
    echo "--- stdout ---"
    cat "$tmp_out"
    echo "--- stderr ---"
    cat "$tmp_err"
    exit 1
fi

if ! grep -q "pirbaba-ripgrep" "$tmp_out"; then
    echo "FAIL $case_name: --help stdout does not contain 'pirbaba-ripgrep'"
    echo "--- stdout ---"
    cat "$tmp_out"
    echo "--- stderr ---"
    cat "$tmp_err"
    exit 1
fi

# Help text must not be empty beyond the program name check above:
# require at least one more non-empty line (usage/options).
lines=$(grep -c . "$tmp_out")
if [ "$lines" -lt 2 ]; then
    echo "FAIL $case_name: --help stdout has $lines non-empty line(s), expected usage text"
    echo "--- stdout ---"
    cat "$tmp_out"
    exit 1
fi

echo "PASS $case_name"
exit 0
