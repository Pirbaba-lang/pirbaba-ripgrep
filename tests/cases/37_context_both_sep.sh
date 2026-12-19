#!/bin/sh
# Case 37: context both sides (-C 1) with separated groups.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Format: path:text for a matching line, path-text for a context line.
# Groups whose context does not touch are separated by a line with
# exactly "--"; lines outside every group are not printed.
# Exit codes: 0 = match, 1 = no match, 2 = error.
# Exact stdout and exit code are compared.

CASE="37_context_both_sep"
PRG=${PRG:-./pirbaba-ripgrep}

tmp=$(mktemp -d) || { echo "FAIL $CASE: cannot create temp dir"; exit 1; }
trap 'rm -rf "$tmp"' 0

cat >"$tmp/input.txt" <<'EOF'
before-one
needle-one
after-one
gap-one
gap-two
before-two
needle-two
after-two
EOF

"$PRG" -C 1 needle "$tmp/input.txt" >"$tmp/actual" 2>"$tmp/stderr"
code=$?

cat >"$tmp/expected" <<EOF
$tmp/input.txt-before-one
$tmp/input.txt:needle-one
$tmp/input.txt-after-one
--
$tmp/input.txt-before-two
$tmp/input.txt:needle-two
$tmp/input.txt-after-two
EOF

if [ "$code" -eq 0 ] && cmp -s "$tmp/expected" "$tmp/actual"; then
    echo "PASS $CASE"
    exit 0
fi

echo "FAIL $CASE: expected exit 0, got $code"
echo "--- expected stdout ---"
cat "$tmp/expected"
echo "--- actual stdout ---"
cat "$tmp/actual"
echo "--- stderr ---"
cat "$tmp/stderr"
echo "--- end ---"
exit 1
