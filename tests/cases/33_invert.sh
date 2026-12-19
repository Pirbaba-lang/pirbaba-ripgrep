#!/bin/sh
# 33_invert: -v prints lines NOT matching the pattern ("path:text").
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Exit 0 when at least one line is selected, 1 when none is, 2 on error.

CASE=33_invert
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

# Mixed file: lines containing "hello" as a substring are dropped;
# case variants, an empty line and unrelated lines are kept, in order.
cat >"$tmp/mixed.txt" <<'EOF'
hello world
goodbye
Hello
say hello again
HELLO
helloworld

final line
EOF
check "invert mixed" 0 -v hello "$tmp/mixed.txt" <<EOF
$tmp/mixed.txt:goodbye
$tmp/mixed.txt:Hello
$tmp/mixed.txt:HELLO
$tmp/mixed.txt:
$tmp/mixed.txt:final line
EOF

# Every line matches: nothing selected, empty stdout, exit 1.
cat >"$tmp/all_match.txt" <<'EOF'
hello
say hello
helloworld
EOF
check "invert all match" 1 -v hello "$tmp/all_match.txt" <<'EOF'
EOF

# No line matches: every line selected, exit 0.
cat >"$tmp/no_match.txt" <<'EOF'
alpha
beta
EOF
check "invert no match" 0 -v hello "$tmp/no_match.txt" <<EOF
$tmp/no_match.txt:alpha
$tmp/no_match.txt:beta
EOF

# Empty file: nothing selected, empty stdout, exit 1.
: >"$tmp/empty.txt"
check "invert empty file" 1 -v hello "$tmp/empty.txt" <<'EOF'
EOF

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
fi
echo "FAIL $CASE"
exit 1
