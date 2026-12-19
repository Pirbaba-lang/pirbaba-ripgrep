#!/bin/sh
# 52_dash_pattern.sh -- "--" ends option parsing, so a pattern that
# itself starts with a dash (e.g. "-needle") is taken as the pattern,
# not as flags. Flags before "--" must still work; everything after
# "--" is positional (pattern first, then paths).
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Exit 0 = pass, 1 = fail. Match exit 0, no-match exit 1, error exit 2.

CASE="52_dash_pattern"
FAILURES=0
CHECKS=0

if [ -z "${PRG:-}" ]; then
    echo "FAIL $CASE: PRG env var is not set"
    exit 1
fi

TMP=$(mktemp -d) || { echo "FAIL $CASE: mktemp failed"; exit 1; }
trap 'rm -rf "$TMP"' EXIT INT TERM

# run_check <name> <expected-exit> <expected-stdout-file> <cmd...>
run_check() {
    _name=$1; _want_code=$2; _want_out=$3; shift 3
    CHECKS=$((CHECKS + 1))
    "$@" >"$TMP/got" 2>"$TMP/err" </dev/null
    _got_code=$?
    if [ "$_got_code" -ne "$_want_code" ]; then
        echo "FAIL $CASE: $_name (exit $_got_code, want $_want_code)"
        FAILURES=$((FAILURES + 1))
        return
    fi
    if ! cmp -s "$_want_out" "$TMP/got"; then
        echo "FAIL $CASE: $_name (stdout differs; -want +got)"
        diff -u "$_want_out" "$TMP/got" | sed 's/^/    /'
        FAILURES=$((FAILURES + 1))
        return
    fi
    echo "PASS $CASE: $_name"
}

# run_check_stdin <name> <expected-exit> <expected-file> <stdin-file> <cmd...>
run_check_stdin() {
    _name=$1; _want_code=$2; _want_out=$3; _in=$4; shift 4
    CHECKS=$((CHECKS + 1))
    "$@" <"$_in" >"$TMP/got" 2>"$TMP/err"
    _got_code=$?
    if [ "$_got_code" -ne "$_want_code" ]; then
        echo "FAIL $CASE: $_name (exit $_got_code, want $_want_code)"
        FAILURES=$((FAILURES + 1))
        return
    fi
    if ! cmp -s "$_want_out" "$TMP/got"; then
        echo "FAIL $CASE: $_name (stdout differs; -want +got)"
        diff -u "$_want_out" "$TMP/got" | sed 's/^/    /'
        FAILURES=$((FAILURES + 1))
        return
    fi
    echo "PASS $CASE: $_name"
}

# Fixture A: "-needle" occurs on lines 1, 3, 5 (inside "--needle"),
# and 7 (twice, printed once). Line 2 lacks the dash, line 4 is
# uppercase, line 6 is one letter short.
cat >"$TMP/a.txt" <<'EOF'
-needle at start
needle plain
prefix -needle suffix
-NEEDLE upper
--needle double dash
-needl short
-needle-needle twice
EOF

cat >"$TMP/b.txt" <<'EOF'
nothing here
another -needle here
-needle
EOF

# 1. Basic: "--" then dash pattern then path.
cat >"$TMP/exp" <<EOF
$TMP/a.txt:-needle at start
$TMP/a.txt:prefix -needle suffix
$TMP/a.txt:--needle double dash
$TMP/a.txt:-needle-needle twice
EOF
run_check "basic" 0 "$TMP/exp" "$PRG" -- -needle "$TMP/a.txt"

# 2. Flag before "--" still applies: -n gives path:line:text.
cat >"$TMP/exp" <<EOF
$TMP/a.txt:1:-needle at start
$TMP/a.txt:3:prefix -needle suffix
$TMP/a.txt:5:--needle double dash
$TMP/a.txt:7:-needle-needle twice
EOF
run_check "line-numbers" 0 "$TMP/exp" "$PRG" -n -- -needle "$TMP/a.txt"

# 3. -i before "--": the uppercase line 4 now matches too.
cat >"$TMP/exp" <<EOF
$TMP/a.txt:-needle at start
$TMP/a.txt:prefix -needle suffix
$TMP/a.txt:-NEEDLE upper
$TMP/a.txt:--needle double dash
$TMP/a.txt:-needle-needle twice
EOF
run_check "ignore-case" 0 "$TMP/exp" "$PRG" -i -- -needle "$TMP/a.txt"

# 4. Multiple paths after the dash pattern, in argument order.
cat >"$TMP/exp" <<EOF
$TMP/a.txt:-needle at start
$TMP/a.txt:prefix -needle suffix
$TMP/a.txt:--needle double dash
$TMP/a.txt:-needle-needle twice
$TMP/b.txt:another -needle here
$TMP/b.txt:-needle
EOF
run_check "multiple-files" 0 "$TMP/exp" "$PRG" -- -needle "$TMP/a.txt" "$TMP/b.txt"

# 5. -c before "--": per-file match counts (4 in a.txt, 2 in b.txt).
cat >"$TMP/exp" <<EOF
$TMP/a.txt:4
$TMP/b.txt:2
EOF
run_check "count" 0 "$TMP/exp" "$PRG" -c -- -needle "$TMP/a.txt" "$TMP/b.txt"

# 6. -l before "--": paths only, once each.
cat >"$TMP/exp" <<EOF
$TMP/a.txt
$TMP/b.txt
EOF
run_check "files-with-matches" 0 "$TMP/exp" "$PRG" -l -- -needle "$TMP/a.txt" "$TMP/b.txt"

# 7. No match for a dash pattern: empty stdout, exit 1.
: >"$TMP/exp"
run_check "no-match" 1 "$TMP/exp" "$PRG" -- -absent "$TMP/a.txt"

# 8. The dash pattern is still a regex by default: '-nee+dle' matches
#    one-or-more e's, so lines 2 and 3 hit, lines 1 and 4 do not.
cat >"$TMP/re.txt" <<'EOF'
-nedle
-needle
-neeedle
needle
EOF
cat >"$TMP/exp" <<EOF
$TMP/re.txt:-needle
$TMP/re.txt:-neeedle
EOF
run_check "regex-after-dashdash" 0 "$TMP/exp" "$PRG" -- '-nee+dle' "$TMP/re.txt"

# 9. -F before "--": '-needle.*' is literal, only the exact line hits.
cat >"$TMP/fixed.txt" <<'EOF'
-needle.*
-needleXYZ
-needle
EOF
cat >"$TMP/exp" <<EOF
$TMP/fixed.txt:-needle.*
EOF
run_check "fixed-string" 0 "$TMP/exp" "$PRG" -F -- '-needle.*' "$TMP/fixed.txt"

# 10. A pattern that is itself a known flag: '-- -n' searches for the
#     literal text "-n" (lines 1, 3, and 4 via "-nn"), not line numbers.
cat >"$TMP/flag.txt" <<'EOF'
-n
n
x -n y
-nn
--
a -- b
-
EOF
cat >"$TMP/exp" <<EOF
$TMP/flag.txt:-n
$TMP/flag.txt:x -n y
$TMP/flag.txt:-nn
EOF
run_check "pattern-is-flag" 0 "$TMP/exp" "$PRG" -- -n "$TMP/flag.txt"

# 11. Same, with the real -n flag before "--": line numbers appear and
#     the pattern is still the literal "-n".
cat >"$TMP/exp" <<EOF
$TMP/flag.txt:1:-n
$TMP/flag.txt:3:x -n y
$TMP/flag.txt:4:-nn
EOF
run_check "flag-then-pattern-is-flag" 0 "$TMP/exp" "$PRG" -n -- -n "$TMP/flag.txt"

# 12. Pattern is exactly "--": the first "--" terminates options, the
#     second is the pattern (lines 5 and 6 of flag.txt).
cat >"$TMP/exp" <<EOF
$TMP/flag.txt:--
$TMP/flag.txt:a -- b
EOF
run_check "pattern-is-dashdash" 0 "$TMP/exp" "$PRG" -- -- "$TMP/flag.txt"

# 13. stdin: no path after the dash pattern reads stdin, no path prefix;
#     with -n before "--", line:text.
cat >"$TMP/in" <<'EOF'
-needle one
needle two
three -needle
EOF
cat >"$TMP/exp" <<'EOF'
-needle one
three -needle
EOF
run_check_stdin "stdin" 0 "$TMP/exp" "$TMP/in" "$PRG" -- -needle

cat >"$TMP/exp" <<'EOF'
1:-needle one
3:three -needle
EOF
run_check_stdin "stdin-line-numbers" 0 "$TMP/exp" "$TMP/in" "$PRG" -n -- -needle

# 14. stdin no-match: exit 1, empty stdout.
: >"$TMP/exp"
run_check_stdin "stdin-no-match" 1 "$TMP/exp" "$TMP/in" "$PRG" -- -absent

# 15. "--" with no pattern after it is a usage error: exit 2, no stdout
#     (stdin is /dev/null via run_check, so this cannot block).
: >"$TMP/exp"
run_check "dashdash-no-pattern" 2 "$TMP/exp" "$PRG" --

# 16. Dash pattern with a missing file: exit 2, no stdout.
: >"$TMP/exp"
run_check "missing-file" 2 "$TMP/exp" "$PRG" -- -needle "$TMP/no_such_file.txt"

if [ "$FAILURES" -eq 0 ]; then
    echo "PASS $CASE ($CHECKS checks)"
    exit 0
fi
echo "FAIL $CASE ($FAILURES of $CHECKS checks failed)"
exit 1
