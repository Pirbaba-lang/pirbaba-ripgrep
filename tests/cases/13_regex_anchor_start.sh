#!/bin/sh
# Case 13: regex anchor start (^)
# '^start' must match only lines beginning with "start" in
# tests/corpus/regex.txt: lines 17, 19 and 22. It must not match
# "at start" (line 18) or "xstart" (line 23).
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.

case_name="13_regex_anchor_start"

if [ -z "${PRG:-}" ]; then
    echo "FAIL $case_name: PRG is not set"
    exit 1
fi

tmp_out=$(mktemp) || exit 1
tmp_exp=$(mktemp) || { rm -f "$tmp_out"; exit 1; }
trap 'rm -f "$tmp_out" "$tmp_exp"' EXIT HUP INT TERM

cat > "$tmp_exp" <<'EOF'
tests/corpus/regex.txt:17:start of line
tests/corpus/regex.txt:19:start end
tests/corpus/regex.txt:22:start
EOF

"$PRG" -n '^start' tests/corpus/regex.txt > "$tmp_out" 2>/dev/null
status=$?

if [ "$status" -ne 0 ]; then
    echo "FAIL $case_name: expected exit code 0, got $status"
    echo "--- expected stdout ---"
    cat "$tmp_exp"
    echo "--- actual stdout ---"
    cat "$tmp_out"
    exit 1
fi

if ! cmp -s "$tmp_exp" "$tmp_out"; then
    echo "FAIL $case_name: stdout mismatch"
    echo "--- expected stdout ---"
    cat "$tmp_exp"
    echo "--- actual stdout ---"
    cat "$tmp_out"
    exit 1
fi

echo "PASS $case_name"
exit 0
