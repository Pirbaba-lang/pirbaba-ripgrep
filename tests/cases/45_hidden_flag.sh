#!/bin/sh
# 45_hidden_flag.sh - pirbaba-ripgrep Step 2 test case
# Run from the repo root with PRG set to the pirbaba-ripgrep binary.
# Case 45: --hidden includes hidden files (and hidden directories)
# in a recursive directory search; without it, recursion skips them
# (the Step 1 default). Visible files are searched either way, and
# results are printed in sorted path order.
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c, path only with -l.
# Exit codes: 0 = match, 1 = no match, 2 = error.
#
# Fixtures are built in a mktemp tree, so expected stdout is exact:
#   tree/.hidden.txt              2 "needle" lines (hidden file)
#   tree/.hiddendir/inside.txt    1 "needle" line  (hidden directory)
#   tree/sub/.hidden_inner.txt    3 "needle" lines (nested hidden file)
#   tree/sub/visible_inner.txt    1 "needle" line  (visible)
#   tree/visible.txt              2 "needle" lines (visible)
# Sorted path order is the order listed above ('.' < 's' < 'v', and
# ".hidden.txt" < ".hiddendir" because '.' < 'd').

CASE="45_hidden_flag"

if [ -z "${PRG:-}" ]; then
    echo "FAIL $CASE: PRG is not set"
    exit 1
fi

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM

fail=0

# check <name> <expected-exit> <args...>  with expected stdout on stdin (heredoc)
check() {
    name=$1
    want_code=$2
    shift 2
    cat > "$tmp/expected"
    "$PRG" "$@" > "$tmp/actual" 2> "$tmp/stderr" < /dev/null
    code=$?
    if [ "$code" -ne "$want_code" ]; then
        echo "FAIL $CASE/$name: exit $code, want $want_code (args: $*)"
        fail=1
        return
    fi
    if ! cmp -s "$tmp/expected" "$tmp/actual"; then
        echo "FAIL $CASE/$name: stdout differs (args: $*)"
        echo "--- expected ---"
        cat "$tmp/expected"
        echo "--- actual ---"
        cat "$tmp/actual"
        echo "--- stderr ---"
        cat "$tmp/stderr"
        fail=1
        return
    fi
    echo "ok $CASE/$name"
}

tree="$tmp/tree"
mkdir -p "$tree/sub" "$tree/.hiddendir" || exit 1

printf '%s\n' \
    'alpha' \
    'needle hidden top' \
    'omega' \
    'needle hidden top again' \
    > "$tree/.hidden.txt" || exit 1

printf '%s\n' \
    'needle hidden dir' \
    'plain' \
    > "$tree/.hiddendir/inside.txt" || exit 1

printf '%s\n' \
    'plain' \
    'needle hidden inner' \
    'needle hidden inner again' \
    'needle hidden inner third' \
    > "$tree/sub/.hidden_inner.txt" || exit 1

printf '%s\n' \
    'plain' \
    'plain again' \
    'needle visible inner' \
    > "$tree/sub/visible_inner.txt" || exit 1

printf '%s\n' \
    'needle visible top' \
    'plain' \
    'needle visible top again' \
    > "$tree/visible.txt" || exit 1

# Default recursion: hidden files and the hidden directory are
# skipped; only the two visible files report, in sorted path order.
check default_recursive_needle 0 needle "$tree" <<EOF
$tree/sub/visible_inner.txt:needle visible inner
$tree/visible.txt:needle visible top
$tree/visible.txt:needle visible top again
EOF

# --hidden recursion: every "needle" line in the tree reports,
# hidden and visible alike, in sorted path order.
check hidden_recursive_needle 0 --hidden needle "$tree" <<EOF
$tree/.hidden.txt:needle hidden top
$tree/.hidden.txt:needle hidden top again
$tree/.hiddendir/inside.txt:needle hidden dir
$tree/sub/.hidden_inner.txt:needle hidden inner
$tree/sub/.hidden_inner.txt:needle hidden inner again
$tree/sub/.hidden_inner.txt:needle hidden inner third
$tree/sub/visible_inner.txt:needle visible inner
$tree/visible.txt:needle visible top
$tree/visible.txt:needle visible top again
EOF

# "needle hidden" occurs only in hidden files / the hidden
# directory, so the default recursion finds nothing: exit 1.
check default_hidden_only_phrase 1 "needle hidden" "$tree" <<'EOF'
EOF

# The same phrase with --hidden finds exactly the hidden lines.
check hidden_hidden_only_phrase 0 --hidden "needle hidden" "$tree" <<EOF
$tree/.hidden.txt:needle hidden top
$tree/.hidden.txt:needle hidden top again
$tree/.hiddendir/inside.txt:needle hidden dir
$tree/sub/.hidden_inner.txt:needle hidden inner
$tree/sub/.hidden_inner.txt:needle hidden inner again
$tree/sub/.hidden_inner.txt:needle hidden inner third
EOF

# --hidden with -n: path:line:text, hidden files included.
check hidden_recursive_needle_n 0 --hidden -n needle "$tree" <<EOF
$tree/.hidden.txt:2:needle hidden top
$tree/.hidden.txt:4:needle hidden top again
$tree/.hiddendir/inside.txt:1:needle hidden dir
$tree/sub/.hidden_inner.txt:2:needle hidden inner
$tree/sub/.hidden_inner.txt:3:needle hidden inner again
$tree/sub/.hidden_inner.txt:4:needle hidden inner third
$tree/sub/visible_inner.txt:3:needle visible inner
$tree/visible.txt:1:needle visible top
$tree/visible.txt:3:needle visible top again
EOF

# Flag order among the leading flags does not matter: -n --hidden
# is the same search as --hidden -n.
check hidden_recursive_needle_n_reversed 0 -n --hidden needle "$tree" <<EOF
$tree/.hidden.txt:2:needle hidden top
$tree/.hidden.txt:4:needle hidden top again
$tree/.hiddendir/inside.txt:1:needle hidden dir
$tree/sub/.hidden_inner.txt:2:needle hidden inner
$tree/sub/.hidden_inner.txt:3:needle hidden inner again
$tree/sub/.hidden_inner.txt:4:needle hidden inner third
$tree/sub/visible_inner.txt:3:needle visible inner
$tree/visible.txt:1:needle visible top
$tree/visible.txt:3:needle visible top again
EOF

# Default recursion with -l: only the visible matching paths.
check default_recursive_needle_l 0 -l needle "$tree" <<EOF
$tree/sub/visible_inner.txt
$tree/visible.txt
EOF

# --hidden with -l: every matching path once, sorted, hidden included.
check hidden_recursive_needle_l 0 --hidden -l needle "$tree" <<EOF
$tree/.hidden.txt
$tree/.hiddendir/inside.txt
$tree/sub/.hidden_inner.txt
$tree/sub/visible_inner.txt
$tree/visible.txt
EOF

# Default recursion with -c: counts for the visible files only;
# the hidden files' counts (2, 1, 3) must not appear.
check default_recursive_needle_c 0 -c needle "$tree" <<EOF
$tree/sub/visible_inner.txt:1
$tree/visible.txt:2
EOF

# --hidden with -c: path:count for every matching file, sorted.
check hidden_recursive_needle_c 0 --hidden -c needle "$tree" <<EOF
$tree/.hidden.txt:2
$tree/.hiddendir/inside.txt:1
$tree/sub/.hidden_inner.txt:3
$tree/sub/visible_inner.txt:1
$tree/visible.txt:2
EOF

# Tree where the only "needle" is in a hidden file: the default
# recursion finds nothing (empty stdout, exit 1)...
tree2="$tmp/tree2"
mkdir -p "$tree2" || exit 1

printf '%s\n' \
    'plain' \
    'needle only hidden' \
    > "$tree2/.only_hidden.txt" || exit 1

printf '%s\n' \
    'plain' \
    'nothing to find here' \
    > "$tree2/visible.txt" || exit 1

check default_only_hidden_match 1 needle "$tree2" <<'EOF'
EOF

# ...and --hidden flips the same search to a match, exit 0.
check hidden_only_hidden_match 0 --hidden needle "$tree2" <<EOF
$tree2/.only_hidden.txt:needle only hidden
EOF

# --hidden does not invent matches: a pattern absent from the whole
# tree, hidden files included, is still empty stdout and exit 1.
check hidden_no_match 1 --hidden zzz_no_such_word "$tree" <<'EOF'
EOF

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
