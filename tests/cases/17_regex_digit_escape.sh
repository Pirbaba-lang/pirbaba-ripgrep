#!/bin/sh
# Case 17: regex digit escape (\d matches one ASCII digit 0-9).
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.

case_name="17_regex_digit_escape"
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

# 1. Bare \d: only the lines of regex.txt containing a digit match.
#    Pure-letter lines (abc, color, foo bar, ...) must not match, so \d
#    is a digit class, not a literal "d".
"$PRG" '\d' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:abc123
tests/corpus/regex.txt:123abc456
tests/corpus/regex.txt:ABC123
tests/corpus/regex.txt:a1b2c3
EOF
check '\d on regex.txt' 0

# 2. Same search with line numbers: path:line:text.
"$PRG" -n '\d' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:1:abc123
tests/corpus/regex.txt:25:123abc456
tests/corpus/regex.txt:26:ABC123
tests/corpus/regex.txt:27:a1b2c3
EOF
check '-n \d on regex.txt' 0

# 3. \d next to literal text: abc\d needs a digit right after "abc".
#    a1b2c3 has digits but no "abc", so it must not match.
"$PRG" 'abc\d' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:abc123
tests/corpus/regex.txt:123abc456
EOF
check 'abc\d on regex.txt' 0

# 4. \d between literals: a\db matches only a1b2c3.
"$PRG" -n 'a\db' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:27:a1b2c3
EOF
check '-n a\db on regex.txt' 0

# 5. Repeated \d needs that many consecutive digits: \d\d\d matches the
#    three-digit runs but not the scattered digits of a1b2c3.
"$PRG" '\d\d\d' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:abc123
tests/corpus/regex.txt:123abc456
tests/corpus/regex.txt:ABC123
EOF
check '\d\d\d on regex.txt' 0

# 6. Anchored \d: ^\d matches only the line starting with a digit,
#    \d$ matches every line ending with a digit.
"$PRG" -n '^\d' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:25:123abc456
EOF
check '-n ^\d on regex.txt' 0

"$PRG" -n '\d$' tests/corpus/regex.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/regex.txt:1:abc123
tests/corpus/regex.txt:25:123abc456
tests/corpus/regex.txt:26:ABC123
tests/corpus/regex.txt:27:a1b2c3
EOF
check '-n \d$ on regex.txt' 0

# 7. Count mode: numbers.txt has 68 lines, all but one ("no numbers
#    here") contain a digit, so -c \d reports 67.
"$PRG" -c '\d' tests/corpus/numbers.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/numbers.txt:67
EOF
check '-c \d on numbers.txt' 0

# 8. \d in a mostly-text file: only the numeric lines of hello.txt match.
"$PRG" -n '\d' tests/corpus/hello.txt >"$out"
code=$?
cat >"$expected" <<'EOF'
tests/corpus/hello.txt:9:123
tests/corpus/hello.txt:10:hello 123 world
tests/corpus/hello.txt:11:123 hello 123
tests/corpus/hello.txt:12:the number is 123
tests/corpus/hello.txt:17:123123123
EOF
check '-n \d on hello.txt' 0

# 9. No digit anywhere: case.txt has no digits, so \d finds nothing;
#    empty stdout and exit 1.
"$PRG" '\d' tests/corpus/case.txt >"$out"
code=$?
: >"$expected"
check '\d on case.txt (no match)' 1

# 10. Stdin: matching lines only, no path prefix. A literal "d" must not
#     match \d, and with -n the prefix is line:text only.
printf 'abc\n123\na1b\nddd\nno digits\n' | "$PRG" '\d' >"$out"
code=$?
cat >"$expected" <<'EOF'
123
a1b
EOF
check '\d on stdin' 0

printf 'abc\n123\na1b\nddd\nno digits\n' | "$PRG" -n '\d' >"$out"
code=$?
cat >"$expected" <<'EOF'
2:123
3:a1b
EOF
check '-n \d on stdin' 0

if [ "$fail" -eq 0 ]; then
    echo "PASS $case_name"
    exit 0
fi
echo "FAIL $case_name"
exit 1
