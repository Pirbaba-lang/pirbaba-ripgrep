#!/bin/sh
# 19_recursive.sh - pirbaba-ripgrep Step 1 test case
# Run from the repo root with PRG set to the pirbaba-ripgrep binary.
# A directory argument is searched recursively: every regular file
# under it (including nested subdirectories) is searched, results
# are printed in sorted path order, hidden files are skipped, and
# binary files are skipped.
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c, path only with -l.
# Exit codes: 0 = match, 1 = no match, 2 = error.
#
# Fixtures: tests/corpus/sub/inner.txt,
#           tests/corpus/sub/deep/deeper.txt,
#           tests/corpus/sub/skip.tmp,
#           tests/corpus/sub/.hidden_inner.txt (hidden, must be skipped),
#           tests/corpus/.hidden.txt (hidden, must be skipped),
#           tests/corpus/binary.bin (binary, must be skipped)

CASE="19_recursive"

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

# Recursive search of sub/: matches in the nested deep/ directory,
# in inner.txt and in skip.tmp, printed in sorted path order
# (deep/deeper.txt < inner.txt < skip.tmp). The hidden file
# .hidden_inner.txt also contains "needle" but must be skipped.
check recursive_needle 0 needle tests/corpus/sub <<'EOF'
tests/corpus/sub/deep/deeper.txt:this deeply nested file contains a needle
tests/corpus/sub/deep/deeper.txt:needle at the bottom of the tree
tests/corpus/sub/inner.txt:this nested file contains a needle
tests/corpus/sub/inner.txt:hello again, needle in a haystack
tests/corpus/sub/skip.tmp:this line contains the needle for searching
tests/corpus/sub/skip.tmp:needle appears again in this tmp file
EOF

# Same recursive search with -n: path:line:text, still sorted.
check recursive_needle_n 0 -n needle tests/corpus/sub <<'EOF'
tests/corpus/sub/deep/deeper.txt:2:this deeply nested file contains a needle
tests/corpus/sub/deep/deeper.txt:3:needle at the bottom of the tree
tests/corpus/sub/inner.txt:2:this nested file contains a needle
tests/corpus/sub/inner.txt:3:hello again, needle in a haystack
tests/corpus/sub/skip.tmp:2:this line contains the needle for searching
tests/corpus/sub/skip.tmp:4:needle appears again in this tmp file
EOF

# Recursive search with -c: one path:count line per matching file,
# in sorted path order; the hidden file contributes nothing.
check recursive_needle_c 0 -c needle tests/corpus/sub <<'EOF'
tests/corpus/sub/deep/deeper.txt:2
tests/corpus/sub/inner.txt:2
tests/corpus/sub/skip.tmp:2
EOF

# Recursive search with -l: matching paths only, once per file,
# in sorted path order.
check recursive_needle_l 0 -l needle tests/corpus/sub <<'EOF'
tests/corpus/sub/deep/deeper.txt
tests/corpus/sub/inner.txt
tests/corpus/sub/skip.tmp
EOF

# A pattern that only occurs in the deepest file still finds it
# through two levels of recursion.
check recursive_deep_only 0 "deeply nested" tests/corpus/sub <<'EOF'
tests/corpus/sub/deep/deeper.txt:this deeply nested file contains a needle
EOF

# Searching the whole corpus root reaches the nested files too.
check recursive_from_root 0 "bottom of the tree" tests/corpus <<'EOF'
tests/corpus/sub/deep/deeper.txt:needle at the bottom of the tree
EOF

# Hidden files are skipped: "hidden inside sub" occurs only in
# sub/.hidden_inner.txt, so a recursive search finds nothing.
check recursive_hidden_skipped 1 "hidden inside sub" tests/corpus/sub <<'EOF'
EOF

# Hidden files are skipped at the top level too: this phrase occurs
# only in tests/corpus/.hidden.txt.
check recursive_hidden_top_skipped 1 "needle in a hidden file" tests/corpus <<'EOF'
EOF

# Binary files are skipped: this phrase occurs only in
# tests/corpus/binary.bin, so a recursive search finds nothing.
check recursive_binary_skipped 1 "tail needle again" tests/corpus <<'EOF'
EOF

# No match anywhere under the directory: empty stdout, exit 1.
check recursive_no_match 1 zzz_no_such_word tests/corpus/sub <<'EOF'
EOF

# A missing directory is an error: empty stdout, exit 2.
check recursive_missing_dir 2 needle tests/corpus/no_such_dir <<'EOF'
EOF

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
