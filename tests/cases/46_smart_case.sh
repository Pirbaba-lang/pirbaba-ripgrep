#!/bin/sh
# Case 46: smart case (-S).
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# An all-lowercase pattern matches case-insensitively; a pattern
# containing an uppercase letter matches case-sensitively.
# Exact stdout and exit code are compared for each sub-check.

PRG=${PRG:-./pirbaba-ripgrep}
CASE_NAME="46_smart_case"
fail=0

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' 0

# check <label> <expected-exit> <actual-exit>
# Expected stdout is in $tmp/expected, actual stdout in $tmp/actual.
check() {
    if [ "$3" -ne "$2" ]; then
        echo "FAIL: $CASE_NAME/$1 exit code: got $3, want $2"
        fail=1
        return
    fi
    if ! cmp -s "$tmp/expected" "$tmp/actual"; then
        echo "FAIL: $CASE_NAME/$1 stdout differs (expected vs actual):"
        diff "$tmp/expected" "$tmp/actual" || true
        fail=1
        return
    fi
    echo "ok: $CASE_NAME/$1"
}

cat > "$tmp/input.txt" <<'EOF'
hello
Hello
HELLO
goodbye
EOF

# 1. All-lowercase pattern: case-insensitive, so Hello (and HELLO) match.
cat > "$tmp/expected" <<EOF
$tmp/input.txt:hello
$tmp/input.txt:Hello
$tmp/input.txt:HELLO
EOF
"$PRG" -S hello "$tmp/input.txt" > "$tmp/actual" 2>/dev/null
code=$?
check "lowercase-pattern-matches-Hello" 0 "$code"

# 2. Pattern with an uppercase letter: case-sensitive, only Hello matches.
cat > "$tmp/expected" <<EOF
$tmp/input.txt:Hello
EOF
"$PRG" -S Hello "$tmp/input.txt" > "$tmp/actual" 2>/dev/null
code=$?
check "capitalised-pattern-matches-only-Hello" 0 "$code"

if [ "$fail" -eq 0 ]; then
    echo "PASS: $CASE_NAME"
    exit 0
else
    echo "FAIL: $CASE_NAME"
    exit 1
fi
