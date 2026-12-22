#!/bin/sh
# Case 28: CRLF line endings.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Fixture: tests/corpus/crlf.txt -- every line ends CRLF (\r\n):
#   1 first line with needle here
#   2 second line plain text
#   3 NEEDLE in upper case
#   4 another needle in the middle
#   5 plain line without the word
#   6 final needle line
# The trailing \r is part of the line terminator, not the line text:
# matched lines are printed with CRLF preserved (rg semantics),
# and the $ anchor matches right after the last visible character.
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c, path only with -l; stdin has no path prefix
# (line:text with -n). Exit codes: 0 = match, 1 = no match, 2 = error.
# Exact stdout is compared byte for byte (cmp), so a stray \r in the
# output fails this case.

CASE="28_crlf"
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
        echo "--- expected stdout (od -c) ---"
        od -c "$tmp/expected"
        echo "--- actual stdout (od -c) ---"
        od -c "$tmp/actual"
        echo "--- stderr ---"
        cat "$tmp/stderr"
        echo "-----------------------"
        failures=$((failures + 1))
    fi
}

# 1. Plain literal search: lines 1, 4, 6, printed without the \r.
"$PRG" needle tests/corpus/crlf.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
: >"$tmp/expected"
printf 'tests/corpus/crlf.txt:first line with needle here\r\n' >>"$tmp/expected"
printf 'tests/corpus/crlf.txt:another needle in the middle\r\n' >>"$tmp/expected"
printf 'tests/corpus/crlf.txt:final needle line\r\n' >>"$tmp/expected"
report literal 0 "$code"

# 2. Same search with -n: path:line:text, still no \r.
"$PRG" -n needle tests/corpus/crlf.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
: >"$tmp/expected"
printf 'tests/corpus/crlf.txt:1:first line with needle here\r\n' >>"$tmp/expected"
printf 'tests/corpus/crlf.txt:4:another needle in the middle\r\n' >>"$tmp/expected"
printf 'tests/corpus/crlf.txt:6:final needle line\r\n' >>"$tmp/expected"
report literal-n 0 "$code"

# 3. Ignore-case also catches the uppercase NEEDLE on line 3.
"$PRG" -i -n needle tests/corpus/crlf.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
: >"$tmp/expected"
printf 'tests/corpus/crlf.txt:1:first line with needle here\r\n' >>"$tmp/expected"
printf 'tests/corpus/crlf.txt:3:NEEDLE in upper case\r\n' >>"$tmp/expected"
printf 'tests/corpus/crlf.txt:4:another needle in the middle\r\n' >>"$tmp/expected"
printf 'tests/corpus/crlf.txt:6:final needle line\r\n' >>"$tmp/expected"
report ignore-case-n 0 "$code"

# 4. End anchor: Step 12 rg semantics -- plain mode-e \r line-er
#    ongsho, tai 'here$' kebol --crlf-ei line 1-e match kore.
"$PRG" --crlf 'here$' tests/corpus/crlf.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
: >"$tmp/expected"
printf 'tests/corpus/crlf.txt:first line with needle here\r\n' >>"$tmp/expected"
report anchor-end 0 "$code"

# 5. End anchor on the last line: --crlf 'line$' matches line 6 only
#    ("plain line without the word" does not end in "line").
"$PRG" -n --crlf 'line$' tests/corpus/crlf.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
: >"$tmp/expected"
printf 'tests/corpus/crlf.txt:6:final needle line\r\n' >>"$tmp/expected"
report anchor-end-last-line 0 "$code"

# 6. Start anchor still anchors at the first character of a CRLF line.
"$PRG" '^final' tests/corpus/crlf.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
: >"$tmp/expected"
printf 'tests/corpus/crlf.txt:final needle line\r\n' >>"$tmp/expected"
report anchor-start 0 "$code"

# 7. Count mode: path:count, counting matching lines only.
"$PRG" -c needle tests/corpus/crlf.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/crlf.txt:3
EOF
report count 0 "$code"

# 8. Count with ignore-case includes the uppercase line.
"$PRG" -i -c needle tests/corpus/crlf.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/crlf.txt:4
EOF
report count-ignore-case 0 "$code"

# 9. Files-with-matches mode: path only, printed once.
"$PRG" -l needle tests/corpus/crlf.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/crlf.txt
EOF
report files-with-matches 0 "$code"

# 10. CRLF on stdin: matching lines only, no path prefix, no \r.
printf 'alpha needle\r\nbeta plain\r\ngamma needle\r\n' \
    | "$PRG" needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
: >"$tmp/expected"
printf 'alpha needle\r\n' >>"$tmp/expected"
printf 'gamma needle\r\n' >>"$tmp/expected"
report stdin 0 "$code"

# 11. CRLF on stdin with -n: line:text, no path prefix, no \r.
printf 'alpha needle\r\nbeta plain\r\ngamma needle\r\n' \
    | "$PRG" -n needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
: >"$tmp/expected"
printf '1:alpha needle\r\n' >>"$tmp/expected"
printf '3:gamma needle\r\n' >>"$tmp/expected"
report stdin-n 0 "$code"

# 12. Mixed LF and CRLF on stdin, final line without any terminator:
#     all three lines match and print identically, LF-terminated.
printf 'one needle\ntwo needle\r\nthree needle' \
    | "$PRG" -n needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
: >"$tmp/expected"
printf '1:one needle\n' >>"$tmp/expected"
printf '2:two needle\r\n' >>"$tmp/expected"
printf '3:three needle\n' >>"$tmp/expected"
report stdin-mixed-endings 0 "$code"

# 13. No match in a CRLF file: empty stdout, exit 1.
"$PRG" zzz_no_such_text_zzz tests/corpus/crlf.txt \
    >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
EOF
report no-match 1 "$code"

# 14. No match on CRLF stdin: empty stdout, exit 1.
printf 'alpha\r\nbeta\r\n' \
    | "$PRG" needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
EOF
report stdin-no-match 1 "$code"

if [ "$failures" -eq 0 ]; then
    echo "PASS: $CASE"
    exit 0
else
    echo "FAIL: $CASE ($failures sub-test(s) failed)"
    exit 1
fi
