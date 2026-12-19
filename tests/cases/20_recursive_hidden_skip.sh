#!/bin/sh
# Case 20: recursive search skips hidden files.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Fixtures: tests/corpus/.hidden.txt, tests/corpus/sub/.hidden_inner.txt
#           (both contain "needle" lines that recursion must NOT report),
#           tests/corpus/sub/inner.txt, tests/corpus/sub/skip.tmp,
#           tests/corpus/sub/deep/deeper.txt (visible, must be reported).
# Recursion: a directory argument is walked recursively, hidden files
# (basename starting with '.') and binary files are skipped, paths are
# printed in sorted order.
# Output format: path:text without -n, path:line:text with -n,
#                path:count with -c, path only with -l.
# Exit codes: 0 = match, 1 = no match, 2 = error.

CASE="20_recursive_hidden_skip"
PRG=${PRG:-./pirbaba-ripgrep}
SUB="tests/corpus/sub"
CORPUS="tests/corpus"
HIDDEN="tests/corpus/.hidden.txt"
HIDDEN_INNER="tests/corpus/sub/.hidden_inner.txt"
fail=0

# check <description> <expected-exit> <expected-stdout> <actual-exit> <actual-stdout>
check() {
    if [ "$4" -ne "$2" ]; then
        echo "FAIL $CASE: $1: exit code $4, expected $2"
        fail=1
        return
    fi
    if [ "$5" != "$3" ]; then
        echo "FAIL $CASE: $1: stdout mismatch"
        echo "--- expected ---"
        printf '%s\n' "$3"
        echo "--- actual ---"
        printf '%s\n' "$5"
        echo "--- end ---"
        fail=1
        return
    fi
}

# 1. Recursive "needle" over sub/: visible files only, sorted paths
#    (deep/deeper.txt < inner.txt < skip.tmp). The three needle lines in
#    sub/.hidden_inner.txt must not appear.
expected=$(cat <<'EOF'
tests/corpus/sub/deep/deeper.txt:this deeply nested file contains a needle
tests/corpus/sub/deep/deeper.txt:needle at the bottom of the tree
tests/corpus/sub/inner.txt:this nested file contains a needle
tests/corpus/sub/inner.txt:hello again, needle in a haystack
tests/corpus/sub/skip.tmp:this line contains the needle for searching
tests/corpus/sub/skip.tmp:needle appears again in this tmp file
EOF
)
actual=$("$PRG" needle "$SUB" 2>/dev/null); code=$?
check "recursive needle skips hidden_inner" 0 "$expected" "$code" "$actual"

# 2. Same recursion with -n: path:line:text, still no hidden file.
expected=$(cat <<'EOF'
tests/corpus/sub/deep/deeper.txt:2:this deeply nested file contains a needle
tests/corpus/sub/deep/deeper.txt:3:needle at the bottom of the tree
tests/corpus/sub/inner.txt:2:this nested file contains a needle
tests/corpus/sub/inner.txt:3:hello again, needle in a haystack
tests/corpus/sub/skip.tmp:2:this line contains the needle for searching
tests/corpus/sub/skip.tmp:4:needle appears again in this tmp file
EOF
)
actual=$("$PRG" -n needle "$SUB" 2>/dev/null); code=$?
check "recursive needle -n skips hidden_inner" 0 "$expected" "$code" "$actual"

# 3. Recursive "hello" over sub/: skip.tmp has no match, and the
#    "hello from the hidden inner file" line must not appear.
expected=$(cat <<'EOF'
tests/corpus/sub/deep/deeper.txt:hello from the deep directory
tests/corpus/sub/deep/deeper.txt:final hello line from deep
tests/corpus/sub/inner.txt:hello from the inner directory
tests/corpus/sub/inner.txt:hello again, needle in a haystack
tests/corpus/sub/inner.txt:final hello line
EOF
)
actual=$("$PRG" hello "$SUB" 2>/dev/null); code=$?
check "recursive hello skips hidden_inner" 0 "$expected" "$code" "$actual"

# 4. "hidden" occurs only inside sub/.hidden_inner.txt, so a recursive
#    search over sub/ finds nothing: empty stdout, exit 1.
actual=$("$PRG" hidden "$SUB" 2>/dev/null); code=$?
check "recursive hidden-only word in sub" 1 "" "$code" "$actual"

# 5. "hidden file fixture" occurs only in corpus/.hidden.txt, so a
#    recursive search over the whole corpus finds nothing: exit 1.
actual=$("$PRG" "hidden file fixture" "$CORPUS" 2>/dev/null); code=$?
check "recursive hidden-only phrase in corpus" 1 "" "$code" "$actual"

# 6. -l recursion: matching visible paths only, sorted, no hidden path.
expected=$(cat <<'EOF'
tests/corpus/sub/deep/deeper.txt
tests/corpus/sub/inner.txt
tests/corpus/sub/skip.tmp
EOF
)
actual=$("$PRG" -l needle "$SUB" 2>/dev/null); code=$?
check "recursive needle -l skips hidden_inner" 0 "$expected" "$code" "$actual"

# 7. -c recursion: path:count for visible files only; the hidden file's
#    count of 3 must not appear.
expected=$(cat <<'EOF'
tests/corpus/sub/deep/deeper.txt:2
tests/corpus/sub/inner.txt:2
tests/corpus/sub/skip.tmp:2
EOF
)
actual=$("$PRG" -c needle "$SUB" 2>/dev/null); code=$?
check "recursive needle -c skips hidden_inner" 0 "$expected" "$code" "$actual"

# 8. Skipping is a recursion rule, not a ban: a hidden file named
#    explicitly on the command line is searched normally.
expected=$(cat <<'EOF'
tests/corpus/.hidden.txt:this line contains the needle in a hidden file
tests/corpus/.hidden.txt:needle hidden second occurrence
EOF
)
actual=$("$PRG" needle "$HIDDEN" 2>/dev/null); code=$?
check "explicit hidden file is searched" 0 "$expected" "$code" "$actual"

# 9. Same for the nested hidden file, with -n.
expected=$(cat <<'EOF'
tests/corpus/sub/.hidden_inner.txt:2:this needle is hidden inside sub
tests/corpus/sub/.hidden_inner.txt:4:needle needle needle
tests/corpus/sub/.hidden_inner.txt:6:final hidden needle line
EOF
)
actual=$("$PRG" -n needle "$HIDDEN_INNER" 2>/dev/null); code=$?
check "explicit hidden_inner file -n" 0 "$expected" "$code" "$actual"

# 10. Recursive no-match: empty stdout, exit 1.
actual=$("$PRG" zzz_no_such_literal_zzz "$SUB" 2>/dev/null); code=$?
check "recursive no match" 1 "" "$code" "$actual"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
else
    echo "FAIL $CASE"
    exit 1
fi
