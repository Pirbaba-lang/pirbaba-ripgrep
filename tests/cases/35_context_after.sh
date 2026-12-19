#!/bin/sh
# Case 35: context after (-A 1) with line numbers.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Fixture: temp file created by this case (mktemp).
# Output format: match lines are path:lineno:text, context lines are
# path-lineno-text. -A 1 prints exactly one line after each match:
# no line before the match, no second line after it.
# Exit codes: 0 = match, 1 = no match, 2 = error.
#
# Stdout is captured to files and compared byte-exact with cmp.

CASE="35_context_after"
PRG=${PRG:-./pirbaba-ripgrep}
fail=0

TMPDIR_CASE=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-35.XXXXXX") || exit 1
trap 'rm -rf "$TMPDIR_CASE"' EXIT INT TERM
FILE="$TMPDIR_CASE/input.txt"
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
        echo "--- expected ---"
        cat "$EXPECTED"
        echo "--- actual ---"
        cat "$ACTUAL"
        echo "--- end ---"
        fail=1
        return
    fi
}

# 1. Match in the middle: match line with colons, exactly one
#    following line with dashes; the line before the match and the
#    second line after it are not printed.
cat >"$FILE" <<'EOF'
alpha
needle one
beta
gamma
EOF
printf '%s:2:needle one\n%s-3-beta\n' "$FILE" "$FILE" >"$EXPECTED"
"$PRG" -A 1 -n needle "$FILE" >"$ACTUAL" 2>/dev/null; code=$?
check "-A 1 -n needle mid-file" 0 "$code"

# 2. Match on the first line: context is line 2 only.
cat >"$FILE" <<'EOF'
needle first
after first
far away
EOF
printf '%s:1:needle first\n%s-2-after first\n' "$FILE" "$FILE" >"$EXPECTED"
"$PRG" -A 1 -n needle "$FILE" >"$ACTUAL" 2>/dev/null; code=$?
check "-A 1 -n needle first line" 0 "$code"

# 3. Match on the last line: no context line exists, so only the
#    match line is printed; still exit 0.
cat >"$FILE" <<'EOF'
alpha
beta
needle last
EOF
printf '%s:3:needle last\n' "$FILE" >"$EXPECTED"
"$PRG" -A 1 -n needle "$FILE" >"$ACTUAL" 2>/dev/null; code=$?
check "-A 1 -n needle last line" 0 "$code"

# 4. No match: empty stdout, exit 1 (no context is invented).
cat >"$FILE" <<'EOF'
alpha
beta
gamma
EOF
: >"$EXPECTED"
"$PRG" -A 1 -n needle "$FILE" >"$ACTUAL" 2>/dev/null; code=$?
check "-A 1 -n needle no match" 1 "$code"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
