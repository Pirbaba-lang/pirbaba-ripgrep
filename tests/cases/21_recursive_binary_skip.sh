#!/bin/sh
# 21_recursive_binary_skip.sh - pirbaba-ripgrep Step 1 test case
# Run from the repo root with PRG set to the pirbaba-ripgrep binary.
# Case 21: recursive directory search skips hidden files/directories
# and binary files, and prints matching paths in sorted order.
# Fixtures: tests/corpus/sub (inner.txt, deep/deeper.txt, skip.tmp,
# .hidden_inner.txt), tests/corpus/binary.bin (contains "needle" but
# also NUL bytes), tests/corpus/.hidden.txt (contains "needle"),
# tests/corpus/hello.txt (no "needle").
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c, path only with -l.
# Exit codes: 0 = match, 1 = no match, 2 = error.

CASE="21_recursive_binary_skip"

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

# Recursive search of tests/corpus/sub for "needle": visible files in
# sorted path order (deep/deeper.txt, inner.txt, skip.tmp); the hidden
# .hidden_inner.txt also contains "needle" and must be skipped.
check recursive_sub_needle 0 needle tests/corpus/sub <<'EOF'
tests/corpus/sub/deep/deeper.txt:this deeply nested file contains a needle
tests/corpus/sub/deep/deeper.txt:needle at the bottom of the tree
tests/corpus/sub/inner.txt:this nested file contains a needle
tests/corpus/sub/inner.txt:hello again, needle in a haystack
tests/corpus/sub/skip.tmp:this line contains the needle for searching
tests/corpus/sub/skip.tmp:needle appears again in this tmp file
EOF

# Same recursive search with -n: path:line:text, still sorted, hidden skipped.
check recursive_sub_needle_n 0 -n needle tests/corpus/sub <<'EOF'
tests/corpus/sub/deep/deeper.txt:2:this deeply nested file contains a needle
tests/corpus/sub/deep/deeper.txt:3:needle at the bottom of the tree
tests/corpus/sub/inner.txt:2:this nested file contains a needle
tests/corpus/sub/inner.txt:3:hello again, needle in a haystack
tests/corpus/sub/skip.tmp:2:this line contains the needle for searching
tests/corpus/sub/skip.tmp:4:needle appears again in this tmp file
EOF

# Same recursive search with -l: path only, once per file, sorted.
check recursive_sub_needle_l 0 -l needle tests/corpus/sub <<'EOF'
tests/corpus/sub/deep/deeper.txt
tests/corpus/sub/inner.txt
tests/corpus/sub/skip.tmp
EOF

# Same recursive search with -c: path:count, sorted. Every visible
# file under sub/ has exactly 2 matching lines; the hidden file
# (3 matching lines) must not appear.
check recursive_sub_needle_c 0 -c needle tests/corpus/sub <<'EOF'
tests/corpus/sub/deep/deeper.txt:2
tests/corpus/sub/inner.txt:2
tests/corpus/sub/skip.tmp:2
EOF

# Build a controlled tree from corpus fixtures so binary skipping is
# tested exactly, without depending on the whole corpus:
#   binary.bin     contains "needle" but is binary (NUL bytes): skip
#   .hidden.txt    contains "needle" but is hidden: skip
#   .hiddendir/    hidden directory containing "needle": skip
#   hello.txt      visible, no "needle"
#   visible.txt    copy of sub/inner.txt, 2 "needle" lines
#   nested/deeper.txt  copy of sub/deep/deeper.txt, 2 "needle" lines
tree="$tmp/tree"
mkdir -p "$tree/nested" "$tree/.hiddendir" || exit 1
cp tests/corpus/binary.bin "$tree/binary.bin" || exit 1
cp tests/corpus/.hidden.txt "$tree/.hidden.txt" || exit 1
cp tests/corpus/sub/.hidden_inner.txt "$tree/.hiddendir/inner.txt" || exit 1
cp tests/corpus/hello.txt "$tree/hello.txt" || exit 1
cp tests/corpus/sub/inner.txt "$tree/visible.txt" || exit 1
cp tests/corpus/sub/deep/deeper.txt "$tree/nested/deeper.txt" || exit 1

# Binary and hidden matches must not appear; visible matches in
# sorted path order (nested/deeper.txt before visible.txt).
check tree_binary_hidden_skipped 0 needle "$tree" <<EOF
$tree/nested/deeper.txt:this deeply nested file contains a needle
$tree/nested/deeper.txt:needle at the bottom of the tree
$tree/visible.txt:this nested file contains a needle
$tree/visible.txt:hello again, needle in a haystack
EOF

# Same tree with -l: only the two visible matching files are listed;
# binary.bin, .hidden.txt and .hiddendir/inner.txt are absent.
check tree_binary_hidden_skipped_l 0 -l needle "$tree" <<EOF
$tree/nested/deeper.txt
$tree/visible.txt
EOF

# Tree where the only "needle" occurrences are in a binary file and
# in hidden files: no visible match, so empty stdout and exit 1.
tree2="$tmp/tree2"
mkdir -p "$tree2/.hiddendir" || exit 1
cp tests/corpus/binary.bin "$tree2/binary.bin" || exit 1
cp tests/corpus/.hidden.txt "$tree2/.hidden.txt" || exit 1
cp tests/corpus/sub/.hidden_inner.txt "$tree2/.hiddendir/inner.txt" || exit 1
cp tests/corpus/hello.txt "$tree2/hello.txt" || exit 1

check tree_only_binary_hidden_match 1 needle "$tree2" <<'EOF'
EOF

check tree_only_binary_hidden_match_l 1 -l needle "$tree2" <<'EOF'
EOF

# Recursive search with no match anywhere under sub/: exit 1.
check recursive_no_match 1 zzz_no_such_word tests/corpus/sub <<'EOF'
EOF

# Missing path is an error: empty stdout, exit 2.
check missing_path 2 needle tests/corpus/does_not_exist_dir <<'EOF'
EOF

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
