#!/bin/sh
# 06_count: -c prints "path:count" (matching lines, not occurrences).
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Exit 0 on match, 1 on no match (zero counts are not printed), 2 on error.

CASE=06_count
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

# Single file. hello.txt has 9 lines containing "hello" but 10 occurrences
# (line 15 is "hello world hello world"), so 9 proves lines are counted.
check "single file count" 0 -c hello tests/corpus/hello.txt <<'EOF'
tests/corpus/hello.txt:9
EOF

# Sparse matches in a larger file: needle on lines 10, 50 and 99 only.
check "sparse count" 0 -c needle tests/corpus/many.txt <<'EOF'
tests/corpus/many.txt:3
EOF

# Larger count, substring matches included (concatenate, scatter, ...).
check "substring count" 0 -c cat tests/corpus/words.txt <<'EOF'
tests/corpus/words.txt:36
EOF

# Multiple explicit files: one path:count line per file.
check "multiple files" 0 -c needle tests/corpus/many.txt tests/corpus/sub/deep/deeper.txt tests/corpus/sub/inner.txt <<'EOF'
tests/corpus/many.txt:3
tests/corpus/sub/deep/deeper.txt:2
tests/corpus/sub/inner.txt:2
EOF

# Directory recursion: paths sorted, hidden files skipped
# (.hidden_inner.txt also contains hello), zero-count files omitted
# (skip.tmp has no hello).
check "directory recursion" 0 -c hello tests/corpus/sub <<'EOF'
tests/corpus/sub/deep/deeper.txt:2
tests/corpus/sub/inner.txt:3
EOF

# No match: nothing printed, exit 1.
check "no match" 1 -c zzzqqqnomatch tests/corpus/hello.txt <<'EOF'
EOF

# Empty file: nothing printed, exit 1.
check "empty file" 1 -c hello tests/corpus/empty.txt <<'EOF'
EOF

# Missing file is an error: nothing on stdout, exit 2.
check "missing file" 2 -c hello tests/corpus/does_not_exist.txt <<'EOF'
EOF

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
fi
echo "FAIL $CASE"
exit 1
