#!/bin/sh
# 07_files_with_matches.sh - pirbaba-ripgrep Step 1 test case
# Run from the repo root with PRG set to the pirbaba-ripgrep binary.
# -l prints only the path of each file that has at least one match,
# once per file, no line numbers and no matching text.
# Exit codes: 0 = match, 1 = no match, 2 = error.

CASE="07_files_with_matches"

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

# Single file with many matches: listed exactly once, path only.
check single_file_once 0 -l hello tests/corpus/hello.txt <<'EOF'
tests/corpus/hello.txt
EOF

# Single file, pattern present in only one line.
check single_match_line 0 -l needle tests/corpus/many.txt <<'EOF'
tests/corpus/many.txt
EOF

# No match in a single file: empty stdout, exit 1.
check no_match 1 -l zzz_no_such_word tests/corpus/hello.txt <<'EOF'
EOF

# Empty file never matches: empty stdout, exit 1.
check empty_file 1 -l hello tests/corpus/empty.txt <<'EOF'
EOF

# Several explicit files: only the matching ones are listed,
# the non-matching file (words.txt) is omitted.
check multiple_files 0 -l hello tests/corpus/hello.txt tests/corpus/words.txt tests/corpus/sub/inner.txt <<'EOF'
tests/corpus/hello.txt
tests/corpus/sub/inner.txt
EOF

# Several explicit files, none matching: empty stdout, exit 1.
check multiple_no_match 1 -l zzz_no_such_word tests/corpus/hello.txt tests/corpus/words.txt <<'EOF'
EOF

# Recursive directory search: matching files under sub/ are listed
# in sorted path order; the hidden file (.hidden_inner.txt, which
# also contains "hello") is skipped, and skip.tmp has no "hello".
check recursive_dir 0 -l hello tests/corpus/sub <<'EOF'
tests/corpus/sub/deep/deeper.txt
tests/corpus/sub/inner.txt
EOF

# Recursive directory search with no match anywhere: exit 1.
check recursive_no_match 1 -l zzz_no_such_word tests/corpus/sub <<'EOF'
EOF

# Missing file is an error: empty stdout, exit 2.
check missing_file 2 -l hello tests/corpus/does_not_exist.txt <<'EOF'
EOF

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
