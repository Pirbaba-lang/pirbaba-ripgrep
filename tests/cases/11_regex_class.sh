#!/bin/sh
# 11_regex_class.sh -- character classes: [abc], [a-z], [^...], \d, \s.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Corpus: tests/corpus/regex.txt (31 lines, see fixture).
set -u

PRG=${PRG:-./pirbaba-ripgrep}
CASE=11_regex_class
F=tests/corpus/regex.txt
fail=0

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM

# check NAME EXPECTED_EXIT ACTUAL_EXIT  (compares $tmp/exp vs $tmp/out)
check() {
    if [ "$2" -ne "$3" ]; then
        echo "FAIL $CASE/$1: exit $3, expected $2"
        fail=1
    elif ! cmp -s "$tmp/exp" "$tmp/out"; then
        echo "FAIL $CASE/$1: stdout differs (expected vs actual):"
        diff -u "$tmp/exp" "$tmp/out" || true
        fail=1
    else
        echo "ok $CASE/$1"
    fi
}

# 1. Simple class [bc]: 'a' followed by b or c.
#    Matches lines 1,2,5,6,7,25 only (aXc/axc/a1b2c3/aaa bbb do not).
"$PRG" 'a[bc]' "$F" >"$tmp/out" 2>"$tmp/err"; code=$?
cat >"$tmp/exp" <<'EOF'
tests/corpus/regex.txt:abc123
tests/corpus/regex.txt:abc
tests/corpus/regex.txt:aaab
tests/corpus/regex.txt:aab
tests/corpus/regex.txt:ab
tests/corpus/regex.txt:123abc456
EOF
check simple_class 0 "$code"

# 2. Digit range repeated: three consecutive digits, with -n (path:line:text).
"$PRG" -n '[0-9][0-9][0-9]' "$F" >"$tmp/out" 2>"$tmp/err"; code=$?
cat >"$tmp/exp" <<'EOF'
tests/corpus/regex.txt:1:abc123
tests/corpus/regex.txt:25:123abc456
tests/corpus/regex.txt:26:ABC123
EOF
check digit_range_line_numbers 0 "$code"

# 3. Uppercase range [A-Z], counted with -c (path:count).
#    Only line 3 (aXc) and line 26 (ABC123) have an uppercase letter.
"$PRG" -c '[A-Z]' "$F" >"$tmp/out" 2>"$tmp/err"; code=$?
cat >"$tmp/exp" <<'EOF'
tests/corpus/regex.txt:2
EOF
check uppercase_range_count 0 "$code"

# 4. Range followed by digit range: [a-c][0-9] -> lines 1, 25, 27.
#    Line 26 (ABC123) must not match: C is not in [a-c].
"$PRG" -n '[a-c][0-9]' "$F" >"$tmp/out" 2>"$tmp/err"; code=$?
cat >"$tmp/exp" <<'EOF'
tests/corpus/regex.txt:1:abc123
tests/corpus/regex.txt:25:123abc456
tests/corpus/regex.txt:27:a1b2c3
EOF
check range_then_digit 0 "$code"

# 5. Negated class [^a-z]: any line with a byte outside a-z
#    (digit, uppercase, or space). Pure-lowercase lines must not match.
"$PRG" '[^a-z]' "$F" >"$tmp/out" 2>"$tmp/err"; code=$?
cat >"$tmp/exp" <<'EOF'
tests/corpus/regex.txt:abc123
tests/corpus/regex.txt:aXc
tests/corpus/regex.txt:foo bar baz
tests/corpus/regex.txt:foo baz
tests/corpus/regex.txt:bar baz foo
tests/corpus/regex.txt:foo bar
tests/corpus/regex.txt:start of line
tests/corpus/regex.txt:at start
tests/corpus/regex.txt:start end
tests/corpus/regex.txt:the end
tests/corpus/regex.txt:123abc456
tests/corpus/regex.txt:ABC123
tests/corpus/regex.txt:a1b2c3
tests/corpus/regex.txt:hello world
tests/corpus/regex.txt:hello  world
tests/corpus/regex.txt:aaa bbb ccc
EOF
check negated_class 0 "$code"

# 6. Shorthand \d: same lines as [0-9] -- 1, 25, 26, 27.
"$PRG" -n '\d' "$F" >"$tmp/out" 2>"$tmp/err"; code=$?
cat >"$tmp/exp" <<'EOF'
tests/corpus/regex.txt:1:abc123
tests/corpus/regex.txt:25:123abc456
tests/corpus/regex.txt:26:ABC123
tests/corpus/regex.txt:27:a1b2c3
EOF
check shorthand_digit 0 "$code"

# 7. Shorthand \s: lines containing whitespace -- 13-20, 28, 29, 30.
"$PRG" '\s' "$F" >"$tmp/out" 2>"$tmp/err"; code=$?
cat >"$tmp/exp" <<'EOF'
tests/corpus/regex.txt:foo bar baz
tests/corpus/regex.txt:foo baz
tests/corpus/regex.txt:bar baz foo
tests/corpus/regex.txt:foo bar
tests/corpus/regex.txt:start of line
tests/corpus/regex.txt:at start
tests/corpus/regex.txt:start end
tests/corpus/regex.txt:the end
tests/corpus/regex.txt:hello world
tests/corpus/regex.txt:hello  world
tests/corpus/regex.txt:aaa bbb ccc
EOF
check shorthand_space 0 "$code"

# 8. Class inside a class context via stdin: -n prints line:text, no path.
printf 'abc\nx1y\nzz9\nno digits\n' | "$PRG" -n '[0-9]' >"$tmp/out" 2>"$tmp/err"; code=$?
cat >"$tmp/exp" <<'EOF'
2:x1y
3:zz9
EOF
check stdin_class_line_numbers 0 "$code"

# 9. No match: 'z' is never followed by a digit in the corpus.
#    Empty stdout, exit 1.
"$PRG" 'z[0-9]' "$F" >"$tmp/out" 2>"$tmp/err"; code=$?
cat >"$tmp/exp" <<'EOF'
EOF
check no_match 1 "$code"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
