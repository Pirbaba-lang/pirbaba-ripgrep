#!/bin/sh
# Case 12: regex negated character class [^...]
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Fixture: tests/corpus/regex.txt
#   1 abc123 / 2 abc / 3 aXc / 4 axc / 5 aaab / 6 aab / 7 ab / 8 b
#   9 color / 10 colour / 11 colr / 12 colouur / 13 foo bar baz
#   14 foo baz / 15 bar baz foo / 16 foo bar / 17 start of line
#   18 at start / 19 start end / 20 the end / 21 end / 22 start
#   23 xstart / 24 endx / 25 123abc456 / 26 ABC123 / 27 a1b2c3
#   28 hello world / 29 hello  world / 30 aaa bbb ccc / 31 xyz
set -u
CASE="12_regex_negclass"
PRG=${PRG:-./pirbaba-ripgrep}
fail=0

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM

check() {
    # check <name> <expected_exit> ; expected stdout on stdin (heredoc),
    # actual stdout in $tmp/out, actual exit in $rc (set by caller).
    name=$1
    want_rc=$2
    cat > "$tmp/want"
    if [ "$rc" -ne "$want_rc" ]; then
        echo "FAIL $CASE/$name: exit $rc, want $want_rc"
        fail=1
    fi
    if ! cmp -s "$tmp/want" "$tmp/out"; then
        echo "FAIL $CASE/$name: stdout differs (want | got):"
        diff "$tmp/want" "$tmp/out" || true
        fail=1
    fi
}

# 1. [^b] excludes exactly 'b': aXc and axc match, abc does not.
"$PRG" -n '^a[^b]c$' tests/corpus/regex.txt > "$tmp/out" 2> "$tmp/err"
rc=$?
check neg_single 0 <<'EOF'
tests/corpus/regex.txt:3:aXc
tests/corpus/regex.txt:4:axc
EOF

# 2. Negated range [^a-z] over whole line: only ABC123 has no
#    lowercase letter (123abc456 contains lowercase, so excluded).
"$PRG" -n '^[^a-z]+$' tests/corpus/regex.txt > "$tmp/out" 2> "$tmp/err"
rc=$?
check neg_range_plus 0 <<'EOF'
tests/corpus/regex.txt:26:ABC123
EOF

# 3. [^0-9] between letters: aab matches; a1b2c3 (digit) does not,
#    and length-anchored aaab/ab do not.
"$PRG" -n '^a[^0-9]b$' tests/corpus/regex.txt > "$tmp/out" 2> "$tmp/err"
rc=$?
check neg_digit_range 0 <<'EOF'
tests/corpus/regex.txt:6:aab
EOF

# 4. [^ ]+ : single-token lines only (no space anywhere in line).
"$PRG" -n '^[^ ]+$' tests/corpus/regex.txt > "$tmp/out" 2> "$tmp/err"
rc=$?
check neg_space_plus 0 <<'EOF'
tests/corpus/regex.txt:1:abc123
tests/corpus/regex.txt:2:abc
tests/corpus/regex.txt:3:aXc
tests/corpus/regex.txt:4:axc
tests/corpus/regex.txt:5:aaab
tests/corpus/regex.txt:6:aab
tests/corpus/regex.txt:7:ab
tests/corpus/regex.txt:8:b
tests/corpus/regex.txt:9:color
tests/corpus/regex.txt:10:colour
tests/corpus/regex.txt:11:colr
tests/corpus/regex.txt:12:colouur
tests/corpus/regex.txt:21:end
tests/corpus/regex.txt:22:start
tests/corpus/regex.txt:23:xstart
tests/corpus/regex.txt:24:endx
tests/corpus/regex.txt:25:123abc456
tests/corpus/regex.txt:26:ABC123
tests/corpus/regex.txt:27:a1b2c3
tests/corpus/regex.txt:31:xyz
EOF

# 5. Without -n: path:text format. [^a] as first char excludes every
#    line starting with 'a' (abc123, abc, aXc, axc, aaab, aab, ab,
#    at start, a1b2c3, aaa bbb ccc).
"$PRG" '^[^a]' tests/corpus/regex.txt > "$tmp/out" 2> "$tmp/err"
rc=$?
check neg_first_char 0 <<'EOF'
tests/corpus/regex.txt:b
tests/corpus/regex.txt:color
tests/corpus/regex.txt:colour
tests/corpus/regex.txt:colr
tests/corpus/regex.txt:colouur
tests/corpus/regex.txt:foo bar baz
tests/corpus/regex.txt:foo baz
tests/corpus/regex.txt:bar baz foo
tests/corpus/regex.txt:foo bar
tests/corpus/regex.txt:start of line
tests/corpus/regex.txt:start end
tests/corpus/regex.txt:the end
tests/corpus/regex.txt:end
tests/corpus/regex.txt:start
tests/corpus/regex.txt:xstart
tests/corpus/regex.txt:endx
tests/corpus/regex.txt:123abc456
tests/corpus/regex.txt:ABC123
tests/corpus/regex.txt:hello world
tests/corpus/regex.txt:hello  world
tests/corpus/regex.txt:xyz
EOF

# 6. No match: every line contains a lowercase letter, digit, or
#    space, so a whole line of [^a-z0-9 ] cannot match. Exit 1, empty.
"$PRG" -n '^[^a-z0-9 ]+$' tests/corpus/regex.txt > "$tmp/out" 2> "$tmp/err"
rc=$?
check neg_no_match 1 <<'EOF'
EOF

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
