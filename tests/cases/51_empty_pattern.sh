#!/bin/sh
# 51_empty_pattern: an empty pattern '' matches every line, including
# blank lines, and exits 0 when the input has at least one line.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Exit 0 on match, 1 on no match, 2 on error.

CASE=51_empty_pattern
PRG=${PRG:-./pirbaba-ripgrep}
fail=0

tmp=$(mktemp -d) || { echo "FAIL $CASE: cannot create temp dir"; exit 1; }
trap 'rm -rf "$tmp"' EXIT INT TERM

# check <desc> <want-exit> <args...>; expected stdout arrives on stdin (heredoc).
check() {
    desc=$1
    want_code=$2
    shift 2
    cat >"$tmp/want"
    "$PRG" "$@" >"$tmp/got" 2>"$tmp/err" </dev/null
    code=$?
    if [ "$code" -ne "$want_code" ] || ! cmp -s "$tmp/want" "$tmp/got"; then
        fail=1
        echo "FAIL $CASE: $desc"
        echo "  want exit $want_code, got exit $code"
        echo "  --- expected stdout ---"
        cat "$tmp/want"
        echo "  --- actual stdout ---"
        cat "$tmp/got"
        echo "  --- actual stderr ---"
        cat "$tmp/err"
        echo "  --- end ---"
    fi
}

# check_stdin <desc> <want-exit> <input-file> <args...>;
# expected stdout arrives on stdin (heredoc), program stdin is <input-file>.
check_stdin() {
    desc=$1
    want_code=$2
    input=$3
    shift 3
    cat >"$tmp/want"
    "$PRG" "$@" >"$tmp/got" 2>"$tmp/err" <"$input"
    code=$?
    if [ "$code" -ne "$want_code" ] || ! cmp -s "$tmp/want" "$tmp/got"; then
        fail=1
        echo "FAIL $CASE: $desc"
        echo "  want exit $want_code, got exit $code"
        echo "  --- expected stdout ---"
        cat "$tmp/want"
        echo "  --- actual stdout ---"
        cat "$tmp/got"
        echo "  --- actual stderr ---"
        cat "$tmp/err"
        echo "  --- end ---"
    fi
}

# Blank line in the middle and a whitespace-only line: both must match.
printf 'alpha\n\n   \nbeta gamma\n' >"$tmp/lines.txt"

# Empty pattern on a file: every line, in order, path:text format.
check "empty pattern matches every line" 0 '' "$tmp/lines.txt" <<EOF
$tmp/lines.txt:alpha
$tmp/lines.txt:
$tmp/lines.txt:   
$tmp/lines.txt:beta gamma
EOF

# Same with -n: path:line:text, blank line keeps its number.
check "empty pattern with -n" 0 -n '' "$tmp/lines.txt" <<EOF
$tmp/lines.txt:1:alpha
$tmp/lines.txt:2:
$tmp/lines.txt:3:   
$tmp/lines.txt:4:beta gamma
EOF

# Empty fixed string behaves the same.
check "empty pattern with -F" 0 -F '' "$tmp/lines.txt" <<EOF
$tmp/lines.txt:alpha
$tmp/lines.txt:
$tmp/lines.txt:   
$tmp/lines.txt:beta gamma
EOF

# Count is the total line count, blank lines included.
check "empty pattern with -c" 0 -c '' "$tmp/lines.txt" <<EOF
$tmp/lines.txt:4
EOF

# Empty pattern on stdin: every line, no path prefix.
check_stdin "empty pattern on stdin" 0 "$tmp/lines.txt" '' <<'EOF'
alpha

   
beta gamma
EOF

# A single blank line is one matching line, not zero.
printf '\n' >"$tmp/blank.txt"
check "empty pattern on single blank line" 0 '' "$tmp/blank.txt" <<EOF
$tmp/blank.txt:
EOF

# An empty file has no lines to match: no stdout, exit 1.
: >"$tmp/empty.txt"
check "empty pattern on empty file" 1 '' "$tmp/empty.txt" <<'EOF'
EOF

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
fi
echo "FAIL $CASE"
exit 1
