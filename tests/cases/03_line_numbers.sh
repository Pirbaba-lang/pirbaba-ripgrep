#!/bin/sh
# Case 03: line numbers (-n).
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Format with -n:    path:line:text   (stdin: line:text)
# Format without -n: path:text        (stdin: text)
# Exit codes: match 0, no match 1, error 2.
# Exact stdout (heredoc) and exit code are compared per sub-test.

CASE="03_line_numbers"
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

# report_exit NAME EXPECTED_EXIT ACTUAL_EXIT  (stdout not compared)
report_exit() {
    if [ "$2" -eq "$3" ]; then
        echo "PASS: $CASE/$1"
    else
        echo "FAIL: $CASE/$1 (expected exit $2, got $3)"
        echo "--- actual stdout ---"
        cat "$tmp/actual"
        echo "--- stderr ---"
        cat "$tmp/stderr"
        echo "-----------------------"
        failures=$((failures + 1))
    fi
}

# 1. Two-digit line numbers, not zero-padded, counting from 1.
"$PRG" -n needle tests/corpus/many.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/many.txt:10:line010 needle
tests/corpus/many.txt:50:line050 needle
tests/corpus/many.txt:99:line099 needle
EOF
report many-needle 0 "$code"

# 2. First line is line 1, last line keeps its real number,
#    non-matching (differently-cased) lines are skipped.
"$PRG" -n hello tests/corpus/hello.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/hello.txt:1:hello world
tests/corpus/hello.txt:4:hello
tests/corpus/hello.txt:7:world hello
tests/corpus/hello.txt:8:say hello to the world
tests/corpus/hello.txt:10:hello 123 world
tests/corpus/hello.txt:11:123 hello 123
tests/corpus/hello.txt:15:hello world hello world
tests/corpus/hello.txt:18:mixed Hello and hello and HELLO
tests/corpus/hello.txt:19:final hello world line
EOF
report hello-first-to-last 0 "$code"

# 3. Same search without -n: path:text, no line number.
"$PRG" hello tests/corpus/hello.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/hello.txt:hello world
tests/corpus/hello.txt:hello
tests/corpus/hello.txt:world hello
tests/corpus/hello.txt:say hello to the world
tests/corpus/hello.txt:hello 123 world
tests/corpus/hello.txt:123 hello 123
tests/corpus/hello.txt:hello world hello world
tests/corpus/hello.txt:mixed Hello and hello and HELLO
tests/corpus/hello.txt:final hello world line
EOF
report hello-no-flag 0 "$code"

# 4. Leading indentation of the matched text is preserved after line:.
"$PRG" -n TODO tests/corpus/code.rs.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/code.rs.txt:9:    // TODO: parse command line arguments
tests/corpus/code.rs.txt:26:    // TODO: support recursive directory search
tests/corpus/code.rs.txt:52:    // TODO: replace placeholder with real logic
tests/corpus/code.rs.txt:74:            // TODO: allow empty pattern to match every line
EOF
report todo-indented 0 "$code"

# 5. A final line without a trailing newline still gets its number
#    and is printed as its own output line.
"$PRG" -n needle tests/corpus/nonl.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/nonl.txt:2:second needle here
tests/corpus/nonl.txt:3:last line needle without newline
EOF
report nonl-last-line 0 "$code"

# 6. Multiple files: numbering restarts at 1 for each file.
"$PRG" -n line tests/corpus/hello.txt tests/corpus/nonl.txt \
    >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
tests/corpus/hello.txt:19:final hello world line
tests/corpus/nonl.txt:1:first line
tests/corpus/nonl.txt:3:last line needle without newline
EOF
report multi-file-restart 0 "$code"

# 7. Stdin with -n: line:text, no path prefix.
printf 'alpha\nbeta needle\ngamma\nneedle again\n' \
    | "$PRG" -n needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
2:beta needle
4:needle again
EOF
report stdin-with-n 0 "$code"

# 8. Stdin without -n: matching lines only, no prefix at all.
printf 'alpha\nbeta needle\ngamma\nneedle again\n' \
    | "$PRG" needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
beta needle
needle again
EOF
report stdin-without-n 0 "$code"

# 9. No match with -n: empty stdout, exit 1.
"$PRG" -n zzz_no_such_text_zzz tests/corpus/hello.txt \
    >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
EOF
report no-match 1 "$code"

# 10. Empty file with -n: empty stdout, exit 1.
"$PRG" -n hello tests/corpus/empty.txt >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
EOF
report empty-file 1 "$code"

# 11. Missing file with -n: error, exit 2.
"$PRG" -n hello tests/corpus/does_not_exist_zzz.txt \
    >"$tmp/actual" 2>"$tmp/stderr"
code=$?
report_exit missing-file 2 "$code"

if [ "$failures" -eq 0 ]; then
    echo "PASS: $CASE"
    exit 0
else
    echo "FAIL: $CASE ($failures sub-test(s) failed)"
    exit 1
fi
