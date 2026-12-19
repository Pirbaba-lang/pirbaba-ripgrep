#!/bin/sh
# Case 50: unreadable file named explicitly.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# A file that cannot be read (chmod 000) and is named explicitly on
# the command line is an error: exit code 2, even when another named
# file matches. Matches from the readable file are still printed,
# whether it comes before or after the unreadable file.
# Output format: path:text without -n, path:line:text with -n.
# Exit codes: 0 = match, 1 = no match, 2 = error.
# Any diagnostic belongs on stderr, so only stdout (compared exact,
# byte for byte with cmp) and the exit code are checked here.
# Root can read a chmod 000 file, so this case skips when run as root.

CASE="50_unreadable"
PRG=${PRG:-./pirbaba-ripgrep}
failures=0

if [ "$(id -u 2>/dev/null)" = "0" ]; then
    echo "SKIP: $CASE (running as root; chmod 000 is still readable)"
    exit 0
fi

tmp=$(mktemp -d) || { echo "FAIL: $CASE (mktemp failed)"; exit 1; }
trap 'chmod 600 "$tmp/unreadable.txt" 2>/dev/null; rm -rf "$tmp"' EXIT INT TERM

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

cat >"$tmp/readable.txt" <<'EOF'
alpha needle
beta plain
gamma needle
EOF

cat >"$tmp/unreadable.txt" <<'EOF'
secret needle
hidden needle
EOF
chmod 000 "$tmp/unreadable.txt"

# 1. Unreadable file alone: empty stdout, exit 2 (not 0, not 1).
"$PRG" needle "$tmp/unreadable.txt" >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<'EOF'
EOF
report unreadable-alone 2 "$code"

# 2. Unreadable file first, readable file second: the error does not
#    stop the search -- the readable file's matches are still printed
#    exactly, and the exit code is still 2.
"$PRG" needle "$tmp/unreadable.txt" "$tmp/readable.txt" \
    >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<EOF
$tmp/readable.txt:alpha needle
$tmp/readable.txt:gamma needle
EOF
report unreadable-first 2 "$code"

# 3. Readable file first, unreadable file second: same exact stdout,
#    and the error overrides the match exit code 0 with 2.
"$PRG" needle "$tmp/readable.txt" "$tmp/unreadable.txt" \
    >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<EOF
$tmp/readable.txt:alpha needle
$tmp/readable.txt:gamma needle
EOF
report unreadable-last 2 "$code"

# 4. Same as 2 with -n: path:line:text for the readable matches,
#    nothing from the unreadable file, exit 2.
"$PRG" -n needle "$tmp/unreadable.txt" "$tmp/readable.txt" \
    >"$tmp/actual" 2>"$tmp/stderr"
code=$?
cat >"$tmp/expected" <<EOF
$tmp/readable.txt:1:alpha needle
$tmp/readable.txt:3:gamma needle
EOF
report unreadable-first-n 2 "$code"

if [ "$failures" -eq 0 ]; then
    echo "PASS: $CASE"
    exit 0
else
    echo "FAIL: $CASE ($failures sub-test(s) failed)"
    exit 1
fi
