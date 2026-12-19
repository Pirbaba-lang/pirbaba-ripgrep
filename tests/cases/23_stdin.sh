#!/bin/sh
# Case 23: stdin search.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# With no path argument the pattern is searched in stdin.
# Format: matching lines only (no path prefix); with -n, line:text.
# Exit codes: match 0, no match 1, error 2.
# Exact stdout (heredoc) and exit code are compared per sub-test.

CASE="23_stdin"
failures=0

if [ -z "${PRG:-}" ]; then
    echo "FAIL: $CASE (PRG is not set)"
    exit 1
fi

tmp=$(mktemp -d) || { echo "FAIL: $CASE (mktemp failed)"; exit 1; }
trap 'rm -rf "$tmp"' 0

# report NAME EXPECTED_EXIT ACTUAL_EXIT
# Compares $tmp/expected against $tmp/actual byte for byte.
report() {
    if [ "$2" -eq "$3" ] && cmp -s "$tmp/expected" "$tmp/actual"; then
        echo "PASS: $CASE/$1"
    else
        echo "FAIL: $CASE/$1 (expected exit $2, got $3)"
        echo "--- expected stdout ---"
        cat "$tmp/expected"
        echo "--- actual stdout ---"
        cat "$tmp/actual"
        echo "--- stderr ---"
        cat "$tmp/stderr"
        echo "-----------------------"
        failures=$((failures + 1))
    fi
}

# 1. Plain stdin: matching lines only, no path prefix, order preserved.
printf 'alpha\nbeta needle\ngamma\nneedle again\n' \
    | "$PRG" needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
beta needle
needle again
EOF
report plain 0 "$code"

# 2. Stdin with -n: line:text, still no path prefix.
printf 'alpha\nbeta needle\ngamma\nneedle again\n' \
    | "$PRG" -n needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
2:beta needle
4:needle again
EOF
report with-n 0 "$code"

# 3. Corpus fixture piped through stdin: same matches as the file search
#    for "hello", but without the tests/corpus/hello.txt: prefix.
cat tests/corpus/hello.txt \
    | "$PRG" hello >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
hello world
hello
world hello
say hello to the world
hello 123 world
123 hello 123
hello world hello world
mixed Hello and hello and HELLO
final hello world line
EOF
report corpus-hello 0 "$code"

# 4. Corpus fixture piped through stdin with -n: line:text, counting
#    from 1, differently-cased lines skipped (case-sensitive default).
cat tests/corpus/hello.txt \
    | "$PRG" -n hello >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
1:hello world
4:hello
7:world hello
8:say hello to the world
10:hello 123 world
11:123 hello 123
15:hello world hello world
18:mixed Hello and hello and HELLO
19:final hello world line
EOF
report corpus-hello-n 0 "$code"

# 5. Pattern containing a space, read from stdin.
printf 'hello world\nhello there\nsay hello world now\n' \
    | "$PRG" "hello world" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
hello world
say hello world now
EOF
report pattern-with-space 0 "$code"

# 6. Ignore-case on stdin.
printf 'needle\nNEEDLE\nNeEdLe here\nplain\n' \
    | "$PRG" -i needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
needle
NEEDLE
NeEdLe here
EOF
report ignore-case 0 "$code"

# 7. Regex on stdin: anchored pattern only matches at line start.
printf 'needle at start\nat end needle\nneedle\n' \
    | "$PRG" '^needle' >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
needle at start
needle
EOF
report regex-anchor 0 "$code"

# 8. A line matching multiple times is printed once.
printf 'needle needle needle\nplain\n' \
    | "$PRG" needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
needle needle needle
EOF
report repeated-printed-once 0 "$code"

# 9. Final stdin line without a trailing newline still matches and is
#    printed as its own output line.
printf 'alpha\nbeta needle' \
    | "$PRG" needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
beta needle
EOF
report no-trailing-newline 0 "$code"

# 10. Same, with -n: the unterminated last line keeps its number.
printf 'alpha\nbeta needle' \
    | "$PRG" -n needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
2:beta needle
EOF
report no-trailing-newline-n 0 "$code"

# 11. No match on stdin: empty stdout, exit 1.
printf 'alpha\nbeta\ngamma\n' \
    | "$PRG" needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
EOF
report no-match 1 "$code"

# 12. No match on stdin with -n: still empty stdout, exit 1.
printf 'alpha\nbeta\ngamma\n' \
    | "$PRG" -n needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
EOF
report no-match-n 1 "$code"

# 13. Empty stdin: empty stdout, exit 1.
printf '' \
    | "$PRG" needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
EOF
report empty-stdin 1 "$code"

# 14. Corpus fixture with no match on stdin: empty stdout, exit 1.
cat tests/corpus/hello.txt \
    | "$PRG" zzz_no_such_text_zzz >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
EOF
report corpus-no-match 1 "$code"

if [ "$failures" -eq 0 ]; then
    echo "PASS: $CASE"
    exit 0
else
    echo "FAIL: $CASE ($failures sub-test(s) failed)"
    exit 1
fi
