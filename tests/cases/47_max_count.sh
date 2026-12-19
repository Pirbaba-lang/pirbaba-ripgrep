#!/bin/sh
# 47_max_count: -m NUM / --max-count=NUM caps matching lines per file,
# not across the whole search: each file may contribute up to NUM lines.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Exit 0 on match, 1 on no match, 2 on error.

CASE=47_max_count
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

# Two files, each with more matching lines than either cap below, so a
# global (rather than per-file) cap would drop the second file entirely.
cat >"$tmp/a.txt" <<'EOF'
needle a one
filler a
needle a two
needle a three
needle a four
EOF

cat >"$tmp/b.txt" <<'EOF'
needle b one
needle b two
needle b three
EOF

# -m 2: first two matching lines from each file, in argument order.
check "-m 2 per file" 0 -m 2 needle "$tmp/a.txt" "$tmp/b.txt" <<EOF
$tmp/a.txt:needle a one
$tmp/a.txt:needle a two
$tmp/b.txt:needle b one
$tmp/b.txt:needle b two
EOF

# --max-count=1: first matching line from each file.
check "--max-count=1 per file" 0 --max-count=1 needle "$tmp/a.txt" "$tmp/b.txt" <<EOF
$tmp/a.txt:needle a one
$tmp/b.txt:needle b one
EOF

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
fi
echo "FAIL $CASE"
exit 1
