#!/bin/sh
# Case 14: regex end anchor ($)
# Env: PRG = path to pirbaba-ripgrep binary, run from repo root.
# The $ anchor must match only at end of line: 'end$' matches
# "start end", "the end" and "end", but not "endx".

case_name="14_regex_anchor_end"
fail=0

tmpdir=$(mktemp -d) || exit 1
trap 'rm -rf "$tmpdir"' EXIT INT TERM

# check <label> <expected-exit> <expected-stdout-file> <actual-exit> <actual-stdout-file>
check() {
    if [ "$2" -ne "$4" ]; then
        echo "FAIL: $case_name ($1: exit $4, expected $2)"
        fail=1
    fi
    if ! cmp -s "$3" "$5"; then
        echo "FAIL: $case_name ($1: stdout differs)"
        echo "--- expected ---"
        cat "$3"
        echo "--- actual ---"
        cat "$5"
        echo "---"
        fail=1
    fi
}

# 1. 'end$' on regex.txt: only lines ending in "end" (not "endx").
cat > "$tmpdir/expected1" <<'EOF'
tests/corpus/regex.txt:start end
tests/corpus/regex.txt:the end
tests/corpus/regex.txt:end
EOF
"$PRG" 'end$' tests/corpus/regex.txt > "$tmpdir/actual1" 2> "$tmpdir/stderr1"
check "end-anchor" 0 "$tmpdir/expected1" $? "$tmpdir/actual1"

# 2. Same search with -n: path:line:text, line numbers 19, 20, 21.
cat > "$tmpdir/expected2" <<'EOF'
tests/corpus/regex.txt:19:start end
tests/corpus/regex.txt:20:the end
tests/corpus/regex.txt:21:end
EOF
"$PRG" -n 'end$' tests/corpus/regex.txt > "$tmpdir/actual2" 2> "$tmpdir/stderr2"
check "end-anchor-line-numbers" 0 "$tmpdir/expected2" $? "$tmpdir/actual2"

# 3. 'abc$' matches the bare "abc" line only, not "abc123"/"123abc456".
cat > "$tmpdir/expected3" <<'EOF'
tests/corpus/regex.txt:abc
EOF
"$PRG" 'abc$' tests/corpus/regex.txt > "$tmpdir/actual3" 2> "$tmpdir/stderr3"
check "abc-anchor" 0 "$tmpdir/expected3" $? "$tmpdir/actual3"

# 4. '123$' matches lines ending in digits 123, not "123abc456".
cat > "$tmpdir/expected4" <<'EOF'
tests/corpus/regex.txt:abc123
tests/corpus/regex.txt:ABC123
EOF
"$PRG" '123$' tests/corpus/regex.txt > "$tmpdir/actual4" 2> "$tmpdir/stderr4"
check "digits-anchor" 0 "$tmpdir/expected4" $? "$tmpdir/actual4"

# 5. 'foo bar$' matches "foo bar" only, not "foo bar baz".
cat > "$tmpdir/expected5" <<'EOF'
tests/corpus/regex.txt:foo bar
EOF
"$PRG" 'foo bar$' tests/corpus/regex.txt > "$tmpdir/actual5" 2> "$tmpdir/stderr5"
check "phrase-anchor" 0 "$tmpdir/expected5" $? "$tmpdir/actual5"

# 6. 'baz$' matches both lines ending in "baz".
cat > "$tmpdir/expected6" <<'EOF'
tests/corpus/regex.txt:foo bar baz
tests/corpus/regex.txt:foo baz
EOF
"$PRG" 'baz$' tests/corpus/regex.txt > "$tmpdir/actual6" 2> "$tmpdir/stderr6"
check "baz-anchor" 0 "$tmpdir/expected6" $? "$tmpdir/actual6"

# 7. Anchor on another fixture: 'world$' in hello.txt.
cat > "$tmpdir/expected7" <<'EOF'
tests/corpus/hello.txt:hello world
tests/corpus/hello.txt:Hello world
tests/corpus/hello.txt:say hello to the world
tests/corpus/hello.txt:hello 123 world
tests/corpus/hello.txt:goodbye world
tests/corpus/hello.txt:hello world hello world
EOF
# Note: "HELLO WORLD" ends in uppercase WORLD, so it must NOT match
# the case-sensitive pattern 'world$' and is absent above.
"$PRG" 'world$' tests/corpus/hello.txt > "$tmpdir/actual7" 2> "$tmpdir/stderr7"
check "world-anchor" 0 "$tmpdir/expected7" $? "$tmpdir/actual7"

# 8. No line ends in "startx": empty stdout, exit 1.
: > "$tmpdir/expected8"
"$PRG" 'startx$' tests/corpus/regex.txt > "$tmpdir/actual8" 2> "$tmpdir/stderr8"
check "no-match" 1 "$tmpdir/expected8" $? "$tmpdir/actual8"

# 9. Stdin: matching lines only, no path prefix; anchor still applies.
cat > "$tmpdir/expected9" <<'EOF'
the end
end
EOF
printf 'endx\nthe end\nend\nending\n' | "$PRG" 'end$' > "$tmpdir/actual9" 2> "$tmpdir/stderr9"
check "stdin-anchor" 0 "$tmpdir/expected9" $? "$tmpdir/actual9"

if [ "$fail" -eq 0 ]; then
    echo "PASS: $case_name"
    exit 0
else
    echo "FAIL: $case_name"
    exit 1
fi
