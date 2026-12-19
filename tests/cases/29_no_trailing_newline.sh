#!/bin/sh
# Case 29: no trailing newline.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Fixture: tests/corpus/nonl.txt
#   line 1: first line\n
#   line 2: second needle here\n
#   line 3: last line needle without newline   (EOF, no trailing \n)
# The final unterminated line is still a line: it must be searchable,
# counted, and numbered like any other, and each match printed must be
# terminated with a newline of its own (so stdout ends with \n even
# though the input does not).
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c, path only with -l; stdin prints text only
# (line:text with -n).
# Exit codes: 0 = match, 1 = no match, 2 = error.
#
# Byte-exactness matters here, so stdout is captured to files and
# compared with cmp: command substitution would strip trailing
# newlines and hide exactly the bug this case exists to catch.

CASE="29_no_trailing_newline"
PRG=${PRG:-./pirbaba-ripgrep}
NONL="tests/corpus/nonl.txt"
fail=0

TMPDIR_CASE=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-29.XXXXXX") || exit 1
trap 'rm -rf "$TMPDIR_CASE"' EXIT INT TERM
EXPECTED="$TMPDIR_CASE/expected"
ACTUAL="$TMPDIR_CASE/actual"

# check <description> <expected-exit> <actual-exit>
# Expected stdout must already be in "$EXPECTED", actual in "$ACTUAL".
check() {
    if [ "$3" -ne "$2" ]; then
        echo "FAIL $CASE: $1: exit code $3, expected $2"
        fail=1
        return
    fi
    if ! cmp -s "$EXPECTED" "$ACTUAL"; then
        echo "FAIL $CASE: $1: stdout mismatch (byte-exact)"
        echo "--- expected (od -c) ---"
        od -c "$EXPECTED"
        echo "--- actual (od -c) ---"
        od -c "$ACTUAL"
        echo "--- end ---"
        fail=1
        return
    fi
}

# 1. Match on the unterminated final line only: printed in full,
#    path-prefixed, and terminated with a newline.
cat >"$EXPECTED" <<'EOF'
tests/corpus/nonl.txt:last line needle without newline
EOF
"$PRG" "without newline" "$NONL" >"$ACTUAL" 2>/dev/null; code=$?
check "final line match" 0 "$code"

# 2. Matches spanning a terminated line and the unterminated final
#    line: both printed, in order, each newline-terminated.
cat >"$EXPECTED" <<'EOF'
tests/corpus/nonl.txt:second needle here
tests/corpus/nonl.txt:last line needle without newline
EOF
"$PRG" needle "$NONL" >"$ACTUAL" 2>/dev/null; code=$?
check "needle across terminated and final lines" 0 "$code"

# 3. Line numbers: the unterminated line is line 3.
cat >"$EXPECTED" <<'EOF'
tests/corpus/nonl.txt:2:second needle here
tests/corpus/nonl.txt:3:last line needle without newline
EOF
"$PRG" -n needle "$NONL" >"$ACTUAL" 2>/dev/null; code=$?
check "needle -n" 0 "$code"

# 4. End anchor matches at EOF without a newline.
cat >"$EXPECTED" <<'EOF'
tests/corpus/nonl.txt:3:last line needle without newline
EOF
"$PRG" -n 'newline$' "$NONL" >"$ACTUAL" 2>/dev/null; code=$?
check "end anchor at EOF" 0 "$code"

# 5. Start anchor on the final line.
cat >"$EXPECTED" <<'EOF'
tests/corpus/nonl.txt:last line needle without newline
EOF
"$PRG" '^last' "$NONL" >"$ACTUAL" 2>/dev/null; code=$?
check "start anchor on final line" 0 "$code"

# 6. A match only on a terminated line is unaffected.
cat >"$EXPECTED" <<'EOF'
tests/corpus/nonl.txt:1:first line
EOF
"$PRG" -n first "$NONL" >"$ACTUAL" 2>/dev/null; code=$?
check "first line -n" 0 "$code"

# 7. Count includes the unterminated final line.
cat >"$EXPECTED" <<'EOF'
tests/corpus/nonl.txt:2
EOF
"$PRG" -c needle "$NONL" >"$ACTUAL" 2>/dev/null; code=$?
check "count includes final line" 0 "$code"

# 8. -l lists the file when only the final line matches.
cat >"$EXPECTED" <<'EOF'
tests/corpus/nonl.txt
EOF
"$PRG" -l "without newline" "$NONL" >"$ACTUAL" 2>/dev/null; code=$?
check "files-with-matches on final line" 0 "$code"

# 9. No match: empty stdout, exit 1 (the missing newline must not
#    manufacture a phantom empty line that matches).
: >"$EXPECTED"
"$PRG" zzz_no_such_literal_zzz "$NONL" >"$ACTUAL" 2>/dev/null; code=$?
check "no match" 1 "$code"

# 10. Stdin without trailing newline: matching line only, no path
#     prefix, newline-terminated on output.
cat >"$EXPECTED" <<'EOF'
last needle without newline
EOF
printf 'first line\nlast needle without newline' |
    "$PRG" needle >"$ACTUAL" 2>/dev/null; code=$?
check "stdin unterminated final line" 0 "$code"

# 11. Stdin with -n: line:text, final unterminated line numbered.
cat >"$EXPECTED" <<'EOF'
2:last needle without newline
EOF
printf 'first line\nlast needle without newline' |
    "$PRG" -n needle >"$ACTUAL" 2>/dev/null; code=$?
check "stdin unterminated final line -n" 0 "$code"

# 12. Stdin that is a single unterminated line.
cat >"$EXPECTED" <<'EOF'
only needle line
EOF
printf 'only needle line' |
    "$PRG" needle >"$ACTUAL" 2>/dev/null; code=$?
check "stdin single unterminated line" 0 "$code"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
