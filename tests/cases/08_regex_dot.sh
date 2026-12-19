#!/bin/sh
# Case 08: regex dot (.) matches exactly one character.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.

case_name="08_regex_dot"
fail=0

if [ -z "$PRG" ]; then
    echo "FAIL $case_name: PRG is not set"
    exit 1
fi

tmpdir=$(mktemp -d) || exit 1
trap 'rm -rf "$tmpdir"' EXIT INT TERM
out="$tmpdir/out"
expected="$tmpdir/expected"

# check <description> <expected-exit-code>
# Compares $out against $expected exactly and the last exit code in $code.
check() {
    if [ "$code" -ne "$2" ]; then
        echo "FAIL $case_name: $1: exit code $code, expected $2"
        fail=1
    fi
    if ! cmp -s "$expected" "$out"; then
        echo "FAIL $case_name: $1: stdout differs (expected vs actual):"
        diff "$expected" "$out" || true
        fail=1
    fi
}

# 1. a.c matches a<any single char>c: abc, aXc, axc, and abc inside longer
#    lines. It must not match e.g. a1b2c3 (no a?c window).
"$PRG" 'a.c' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:abc123
tests/corpus/regex.txt:abc
tests/corpus/regex.txt:aXc
tests/corpus/regex.txt:axc
tests/corpus/regex.txt:123abc456
EOF
check "a.c on regex.txt" 0

# 2. One dot vs two dots, with line numbers: col.r matches only color,
#    col..r matches only colour.
"$PRG" -n 'col.r' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:9:color
EOF
check "-n col.r on regex.txt" 0

"$PRG" -n 'col..r' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:10:colour
EOF
check "-n col..r on regex.txt" 0

# 3. Dot matches a space: foo.bar matches "foo bar" lines, not "foo baz".
"$PRG" -n 'foo.bar' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:13:foo bar baz
tests/corpus/regex.txt:16:foo bar
EOF
check "-n foo.bar on regex.txt" 0

# 4. Dot requires a character: a..c needs two chars between a and c, so
#    none of abc/aXc/axc match; no match means empty stdout and exit 1.
"$PRG" 'a..c' tests/corpus/regex.txt >"$out"
code=$?
: >"$expected"
check "a..c on regex.txt (no match)" 1

# 5. A lone dot matches every non-empty line; regex.txt has 31 such lines.
"$PRG" -c '.' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:31
EOF
check "-c . on regex.txt" 0

# 6. Stdin: matching lines only, no path prefix; "ac" must not match a.c
#    because the dot needs exactly one character.
printf 'abc\nac\naXc\nxyz\n' | "$PRG" 'a.c' >"$out"
code=$?
cat >"$expected" <<'EOF'
abc
aXc
EOF
check "a.c on stdin" 0

if [ "$fail" -eq 0 ]; then
    echo "PASS $case_name"
    exit 0
fi
echo "FAIL $case_name"
exit 1
