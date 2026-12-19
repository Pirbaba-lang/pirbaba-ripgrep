#!/bin/sh
# Case 56: a nested .ignore applies only within its own directory.
# Env: PRG = path to pirbaba-ripgrep binary.
# Self-contained: builds a scratch tree with mktemp containing a
# target.txt at the root and another target.txt under sub/, where
# sub/.ignore lists target.txt. A recursive search of the root must
# skip sub/target.txt but still search the same-named root
# target.txt: the nested ignore rule must not leak upwards. A
# visible.txt under sub/ that is not ignored must still be searched,
# so sub/ itself is not pruned.
# Output format: path:text without -n, path:line:text with -n,
#                path:count with -c, path only with -l.
# Results are printed in sorted path order.
# Exit codes: 0 = match, 1 = no match, 2 = error.
# Exact stdout and exit code are compared per sub-test.

CASE="56_nested_ignore"
fail=0

if [ -z "${PRG:-}" ]; then
    echo "FAIL $CASE: PRG is not set"
    exit 1
fi

tmp=$(mktemp -d) || { echo "FAIL $CASE: mktemp failed"; exit 1; }
trap 'rm -rf "$tmp"' 0 INT TERM

mkdir -p "$tmp/sub" || { echo "FAIL $CASE: mkdir failed"; exit 1; }

printf '%s\n' 'target.txt' > "$tmp/sub/.ignore"
printf '%s\n' \
    'needle in root target' \
    'second needle in root target' \
    > "$tmp/target.txt"
printf '%s\n' \
    'needle in sub target' \
    'second needle in sub target' \
    > "$tmp/sub/target.txt"
printf '%s\n' \
    'needle in sub visible' \
    > "$tmp/sub/visible.txt"

# check <name> <expected-exit> <args...>
# Expected stdout must already be written to "$tmp/.expected".
check() {
    name=$1
    want_code=$2
    shift 2
    "$PRG" "$@" > "$tmp/.actual" 2> "$tmp/stderr" < /dev/null
    code=$?
    if [ "$code" -ne "$want_code" ]; then
        echo "FAIL $CASE/$name: exit $code, want $want_code (args: $*)"
        fail=1
        return
    fi
    if ! cmp -s "$tmp/.expected" "$tmp/.actual"; then
        echo "FAIL $CASE/$name: stdout differs (args: $*)"
        echo "--- expected ---"
        cat "$tmp/.expected"
        echo "--- actual ---"
        cat "$tmp/.actual"
        echo "--- stderr ---"
        cat "$tmp/stderr"
        fail=1
        return
    fi
    echo "ok $CASE/$name"
}

# 1. Recursive search of the root: sub/target.txt is ignored by
#    sub/.ignore, but the same-named root target.txt is searched,
#    and the non-ignored sub/visible.txt is searched too. Sorted
#    path order: sub/visible.txt < target.txt.
printf '%s\n' \
    "$tmp/sub/visible.txt:needle in sub visible" \
    "$tmp/target.txt:needle in root target" \
    "$tmp/target.txt:second needle in root target" \
    > "$tmp/.expected"
check root_searched_sub_ignored 0 needle "$tmp"

# 2. Same with -n: path:line:text, still no sub/target.txt.
printf '%s\n' \
    "$tmp/sub/visible.txt:1:needle in sub visible" \
    "$tmp/target.txt:1:needle in root target" \
    "$tmp/target.txt:2:second needle in root target" \
    > "$tmp/.expected"
check nested_ignore_line_numbers 0 -n needle "$tmp"

# 3. Same with -c: one path:count line per matching file; the
#    ignored sub/target.txt contributes no count.
printf '%s\n' \
    "$tmp/sub/visible.txt:1" \
    "$tmp/target.txt:2" \
    > "$tmp/.expected"
check nested_ignore_count 0 -c needle "$tmp"

# 4. Same with -l: matching paths only, once per file; the ignored
#    sub/target.txt is not listed.
printf '%s\n' \
    "$tmp/sub/visible.txt" \
    "$tmp/target.txt" \
    > "$tmp/.expected"
check nested_ignore_files_with_matches 0 -l needle "$tmp"

# 5. A phrase occurring only in the ignored sub/target.txt: a
#    recursive search of the root finds nothing (empty stdout,
#    exit 1).
: > "$tmp/.expected"
check sub_only_phrase_no_match 1 'needle in sub target' "$tmp"

# 6. A phrase occurring only in the root target.txt is found,
#    proving the nested rule does not ignore the root file.
printf '%s\n' \
    "$tmp/target.txt:second needle in root target" \
    > "$tmp/.expected"
check root_only_phrase_match 0 'second needle in root target' "$tmp"

# 7. Searching sub/ directly still honours sub/.ignore: only the
#    visible file's match is reported.
printf '%s\n' \
    "$tmp/sub/visible.txt:needle in sub visible" \
    > "$tmp/.expected"
check search_sub_directly 0 needle "$tmp/sub"

# 8. No match anywhere: empty stdout, exit 1.
: > "$tmp/.expected"
check nested_ignore_no_match 1 zzz_no_such_word_zzz "$tmp"

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
