#!/bin/sh
# Case 36: before-context (-B 2) combined with line numbers (-n).
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Every invocation is exactly: "$PRG" -B 2 -n PATTERN [FILE]
# Format: context lines are path-line-text, match lines are
# path:line:text; on stdin they are line-text and line:text.
# Non-contiguous groups are separated by a line containing only --.
# Exit codes: match 0, no match 1, error 2.
# Exact stdout (byte for byte, via cmp) and exit code are compared.

CASE="36_context_before"
PRG=${PRG:-./pirbaba-ripgrep}
failures=0

tmp=$(mktemp -d) || { echo "FAIL: $CASE (mktemp failed)"; exit 1; }
trap 'rm -rf "$tmp"' 0

# check DESC EXPECTED_EXIT PATTERN [FILE]
# Expected stdout arrives on stdin (heredoc) and is compared exactly.
check() {
    desc=$1
    want_code=$2
    shift 2
    cat >"$tmp/expected"
    "$PRG" -B 2 -n "$@" >"$tmp/actual" 2>"$tmp/stderr" </dev/null
    code=$?
    if [ "$code" -eq "$want_code" ] && cmp -s "$tmp/expected" "$tmp/actual"; then
        echo "PASS: $CASE/$desc"
    else
        echo "FAIL: $CASE/$desc (expected exit $want_code, got $code)"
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

# 1. Basic: exactly the two lines before the match are printed as
#    context; the third line before and all lines after are omitted.
cat >"$tmp/basic.txt" <<'EOF'
too-early
before-one
before-two
needle here
after-one
after-two
EOF
check basic 0 needle "$tmp/basic.txt" <<EOF
$tmp/basic.txt-2-before-one
$tmp/basic.txt-3-before-two
$tmp/basic.txt:4:needle here
EOF

# 2. Match on line 2: only one context line exists, so only it prints.
cat >"$tmp/start.txt" <<'EOF'
before-only
needle early
after
EOF
check near-start 0 needle "$tmp/start.txt" <<EOF
$tmp/start.txt-1-before-only
$tmp/start.txt:2:needle early
EOF

# 3. Match on the first line: no context lines at all.
cat >"$tmp/first.txt" <<'EOF'
needle first
after
EOF
check first-line 0 needle "$tmp/first.txt" <<EOF
$tmp/first.txt:1:needle first
EOF

# 4. Two matches far apart: each gets its own two context lines and
#    the groups are separated by a lone -- line.
cat >"$tmp/separated.txt" <<'EOF'
a1
a2
a3
needle one
gap1
gap2
gap3
b1
b2
needle two
after
EOF
check separated-groups 0 needle "$tmp/separated.txt" <<EOF
$tmp/separated.txt-2-a2
$tmp/separated.txt-3-a3
$tmp/separated.txt:4:needle one
--
$tmp/separated.txt-8-b1
$tmp/separated.txt-9-b2
$tmp/separated.txt:10:needle two
EOF

# 5. Touching groups: the second match's context starts immediately
#    after the first match, so output is contiguous with no --.
cat >"$tmp/touching.txt" <<'EOF'
early
before-one
before-two
needle one
middle-one
middle-two
needle two
after
EOF
check touching-groups 0 needle "$tmp/touching.txt" <<EOF
$tmp/touching.txt-2-before-one
$tmp/touching.txt-3-before-two
$tmp/touching.txt:4:needle one
$tmp/touching.txt-5-middle-one
$tmp/touching.txt-6-middle-two
$tmp/touching.txt:7:needle two
EOF

# 6. Overlapping groups: the first match falls inside the second
#    match's before-context. It is printed once, as a match line
#    (colons), never duplicated as a context line, and no -- appears.
cat >"$tmp/overlap.txt" <<'EOF'
early
before-one
before-two
needle one
between
needle two
after
EOF
check overlapping-groups 0 needle "$tmp/overlap.txt" <<EOF
$tmp/overlap.txt-2-before-one
$tmp/overlap.txt-3-before-two
$tmp/overlap.txt:4:needle one
$tmp/overlap.txt-5-between
$tmp/overlap.txt:6:needle two
EOF

# 7. Stdin: context is line-text, the match is line:text, no path.
printf 'too-early\nbefore-one\nbefore-two\nneedle stdin\nafter\n' \
    | "$PRG" -B 2 -n needle >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
2-before-one
3-before-two
4:needle stdin
EOF
if [ "$code" -eq 0 ] && cmp -s "$tmp/expected" "$tmp/actual"; then
    echo "PASS: $CASE/stdin"
else
    echo "FAIL: $CASE/stdin (expected exit 0, got $code)"
    echo "--- expected stdout ---"
    cat "$tmp/expected"
    echo "--- actual stdout ---"
    cat "$tmp/actual"
    echo "--- stderr ---"
    cat "$tmp/stderr"
    echo "-----------------------"
    failures=$((failures + 1))
fi

# 8. No match: empty stdout (no context either), exit 1.
check no-match 1 zzz_no_such_text_zzz "$tmp/basic.txt" <<EOF
EOF

if [ "$failures" -eq 0 ]; then
    echo "PASS: $CASE"
    exit 0
else
    echo "FAIL: $CASE ($failures sub-test(s) failed)"
    exit 1
fi
