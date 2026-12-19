#!/bin/sh
# Case 57: overlapping context groups (-C 2) are merged.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Fixture: temp file created by this case (mktemp).
# Output format: match lines are path:lineno:text, context lines are
# path-lineno-text. When the -C 2 windows of two matches overlap,
# they form one continuous group: every line in the union is printed
# exactly once (no duplicate context lines), and no "--" group
# separator is printed between the overlapping groups. Lines outside
# every window are not printed.
# Exit codes: 0 = match, 1 = no match, 2 = error.
#
# Stdout is captured to files and compared byte-exact with cmp, so
# the exact comparison itself proves there are no duplicated lines
# and no "--" separator in the merged output.

CASE="57_context_overlap"
PRG=${PRG:-./pirbaba-ripgrep}
fail=0

TMPDIR_CASE=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-57.XXXXXX") || exit 1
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

# 1. Two matches three lines apart: the first window is lines 2-6,
#    the second is lines 5-9. Lines 5 and 6 are after-context of the
#    first match and before-context of the second; the merged group
#    is lines 2-9 with lines 5 and 6 printed once each and no "--"
#    separator. Lines 1 and 10 are outside both windows.
cat >"$FILE" <<'EOF'
outside-before
ctx-2
ctx-3
needle-one
ctx-5
ctx-6
needle-two
ctx-8
ctx-9
outside-after
EOF
printf '%s-2-ctx-2\n%s-3-ctx-3\n%s:4:needle-one\n%s-5-ctx-5\n%s-6-ctx-6\n%s:7:needle-two\n%s-8-ctx-8\n%s-9-ctx-9\n' \
    "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" >"$EXPECTED"
"$PRG" -C 2 -n needle "$FILE" >"$ACTUAL" 2>/dev/null; code=$?
check "-C 2 -n needle overlapping windows merged" 0 "$code"

# 2. Second match inside the first match's after-context: the first
#    window is lines 2-6, the second is lines 4-8. Line 5 is context
#    for both matches and line 6 is a match that also falls in the
#    first window; the merged group is lines 2-8, line 6 is printed
#    once as a match line (colons), and there is no "--" separator.
cat >"$FILE" <<'EOF'
outside-before
ctx-2
ctx-3
needle-one
ctx-5
needle-two
ctx-7
ctx-8
outside-after
EOF
printf '%s-2-ctx-2\n%s-3-ctx-3\n%s:4:needle-one\n%s-5-ctx-5\n%s:6:needle-two\n%s-7-ctx-7\n%s-8-ctx-8\n' \
    "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" >"$EXPECTED"
"$PRG" -C 2 -n needle "$FILE" >"$ACTUAL" 2>/dev/null; code=$?
check "-C 2 -n needle match inside after-context merged" 0 "$code"

# 3. Chain of three matches, each window overlapping the next:
#    windows are lines 2-6, 5-9 and 8-12. Merging is transitive, so
#    the output is the single continuous group lines 2-12 with the
#    shared lines 5, 6, 8 and 9 printed once each and no "--"
#    separator anywhere. Lines 1 and 13 are outside every window.
cat >"$FILE" <<'EOF'
outside-before
ctx-2
ctx-3
needle-one
ctx-5
ctx-6
needle-two
ctx-8
ctx-9
needle-three
ctx-11
ctx-12
outside-after
EOF
printf '%s-2-ctx-2\n%s-3-ctx-3\n%s:4:needle-one\n%s-5-ctx-5\n%s-6-ctx-6\n%s:7:needle-two\n%s-8-ctx-8\n%s-9-ctx-9\n%s:10:needle-three\n%s-11-ctx-11\n%s-12-ctx-12\n' \
    "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" "$FILE" >"$EXPECTED"
"$PRG" -C 2 -n needle "$FILE" >"$ACTUAL" 2>/dev/null; code=$?
check "-C 2 -n needle three-match overlap chain merged" 0 "$code"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
