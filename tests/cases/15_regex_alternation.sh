#!/bin/sh
# Case 15: regex alternation (a|b and grouped (a|b)).
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Fixtures: tests/corpus/regex.txt (31 lines; see line numbers below)
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c, path only with -l; stdin prints matching
# lines only (no path prefix).
# Exit codes: 0 = match, 1 = no match, 2 = error.

CASE="15_regex_alternation"
PRG=${PRG:-./pirbaba-ripgrep}
REGEX="tests/corpus/regex.txt"
fail=0

# check <description> <expected-exit> <expected-stdout> <actual-exit> <actual-stdout>
check() {
    if [ "$4" -ne "$2" ]; then
        echo "FAIL $CASE: $1: exit code $4, expected $2"
        fail=1
        return
    fi
    if [ "$5" != "$3" ]; then
        echo "FAIL $CASE: $1: stdout mismatch"
        echo "--- expected ---"
        printf '%s\n' "$3"
        echo "--- actual ---"
        printf '%s\n' "$5"
        echo "--- end ---"
        fail=1
        return
    fi
}

# 1. Simple two-way alternation: either spelling matches, near-misses
#    colr (line 11) and colouur (line 12) do not.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:color
tests/corpus/regex.txt:colour
EOF
)
actual=$("$PRG" 'color|colour' "$REGEX" 2>/dev/null); code=$?
check "color|colour" 0 "$expected" "$code" "$actual"

# 2. Alternation with -n: any line containing foo or bar, printed once
#    even when both branches match (lines 13, 15, 16).
expected=$(cat <<'EOF'
tests/corpus/regex.txt:13:foo bar baz
tests/corpus/regex.txt:14:foo baz
tests/corpus/regex.txt:15:bar baz foo
tests/corpus/regex.txt:16:foo bar
EOF
)
actual=$("$PRG" -n 'foo|bar' "$REGEX" 2>/dev/null); code=$?
check "foo|bar -n" 0 "$expected" "$code" "$actual"

# 3. Grouped alternation: (foo|bar) baz requires baz after either word,
#    so "foo bar" (line 16) is excluded.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:13:foo bar baz
tests/corpus/regex.txt:14:foo baz
tests/corpus/regex.txt:15:bar baz foo
EOF
)
actual=$("$PRG" '(foo|bar) baz' "$REGEX" 2>/dev/null); code=$?
check "(foo|bar) baz" 0 "$expected" "$code" "$actual"

# 4. Ungrouped precedence contrast: foo|bar baz means foo anywhere OR
#    "bar baz", so line 16 (foo, no baz) is back in.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:foo bar baz
tests/corpus/regex.txt:foo baz
tests/corpus/regex.txt:bar baz foo
tests/corpus/regex.txt:foo bar
EOF
)
actual=$("$PRG" 'foo|bar baz' "$REGEX" 2>/dev/null); code=$?
check "foo|bar baz precedence" 0 "$expected" "$code" "$actual"

# 5. Anchored grouped alternation: whole line is start or end only;
#    "start end", "the end", "xstart", "endx" must not match.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:21:end
tests/corpus/regex.txt:22:start
EOF
)
actual=$("$PRG" -n '^(start|end)$' "$REGEX" 2>/dev/null); code=$?
check "^(start|end)$ -n" 0 "$expected" "$code" "$actual"

# 6. Three-way anchored alternation.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:2:abc
tests/corpus/regex.txt:8:b
tests/corpus/regex.txt:31:xyz
EOF
)
actual=$("$PRG" -n '^(abc|b|xyz)$' "$REGEX" 2>/dev/null); code=$?
check "^(abc|b|xyz)$ -n" 0 "$expected" "$code" "$actual"

# 7. Alternation matches as substring, case-sensitive: abc inside
#    longer lines matches, ABC123 (line 26) does not.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:abc123
tests/corpus/regex.txt:abc
tests/corpus/regex.txt:123abc456
tests/corpus/regex.txt:xyz
EOF
)
actual=$("$PRG" 'abc|xyz' "$REGEX" 2>/dev/null); code=$?
check "abc|xyz substring" 0 "$expected" "$code" "$actual"

# 8. Only one branch present in the file: still a match, exit 0.
expected=$(cat <<'EOF'
tests/corpus/regex.txt:colour
EOF
)
actual=$("$PRG" 'colour|qqq_no_such_branch' "$REGEX" 2>/dev/null); code=$?
check "one branch matches" 0 "$expected" "$code" "$actual"

# 9. Count mode: -c prints path:count of matching lines (foo|bar = 4).
expected=$(cat <<'EOF'
tests/corpus/regex.txt:4
EOF
)
actual=$("$PRG" -c 'foo|bar' "$REGEX" 2>/dev/null); code=$?
check "foo|bar -c" 0 "$expected" "$code" "$actual"

# 10. Files-with-matches mode: -l prints the path only, once.
expected=$(cat <<'EOF'
tests/corpus/regex.txt
EOF
)
actual=$("$PRG" -l 'color|colour' "$REGEX" 2>/dev/null); code=$?
check "color|colour -l" 0 "$expected" "$code" "$actual"

# 11. Stdin: matching lines only, no path prefix.
expected=$(cat <<'EOF'
cat
dog
hot dog stand
EOF
)
actual=$(printf 'cat\nbird\ndog\nhot dog stand\nfish\n' | "$PRG" 'cat|dog' 2>/dev/null); code=$?
check "stdin cat|dog" 0 "$expected" "$code" "$actual"

# 12. Stdin with -n: line:text, still no path prefix.
expected=$(cat <<'EOF'
1:cat
3:dog
4:hot dog stand
EOF
)
actual=$(printf 'cat\nbird\ndog\nhot dog stand\nfish\n' | "$PRG" -n 'cat|dog' 2>/dev/null); code=$?
check "stdin cat|dog -n" 0 "$expected" "$code" "$actual"

# 13. No branch matches: empty stdout, exit 1.
actual=$("$PRG" 'qqq_no_such|zzz_no_such' "$REGEX" 2>/dev/null); code=$?
check "no branch matches" 1 "" "$code" "$actual"

# 14. No branch matches with -n: still empty stdout, exit 1.
actual=$("$PRG" -n '^(qqq|zzz)$' "$REGEX" 2>/dev/null); code=$?
check "no branch matches -n" 1 "" "$code" "$actual"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
