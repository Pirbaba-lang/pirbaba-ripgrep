#!/bin/sh
# Case 44: --no-ignore searches files ignored by .gitignore.
# Env: PRG = path to pirbaba-ripgrep binary.
# Self-contained: builds a scratch tree with mktemp containing a
# .gitignore that ignores ignored.txt, plus a visible.txt that is
# not ignored. A default recursive search must skip ignored.txt;
# the same search with --no-ignore must search it.
# Output format: path:text without -n, path:line:text with -n,
#                path:count with -c, path only with -l.
# Results are printed in sorted path order.
# Exit codes: 0 = match, 1 = no match, 2 = error.
# Exact stdout and exit code are compared per sub-test.

CASE="44_no_ignore"
fail=0

if [ -z "${PRG:-}" ]; then
    echo "FAIL $CASE: PRG is not set"
    exit 1
fi

tmp=$(mktemp -d) || { echo "FAIL $CASE: mktemp failed"; exit 1; }
trap 'rm -rf "$tmp"' 0 INT TERM

mkdir -p "$tmp/.git" || { echo "FAIL $CASE: mkdir failed"; exit 1; }
printf '%s\n' 'ignored.txt' > "$tmp/.gitignore"
printf '%s\n' \
    'needle in ignored file' \
    'second needle in ignored file' \
    > "$tmp/ignored.txt"
printf '%s\n' \
    'needle in visible file' \
    > "$tmp/visible.txt"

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

# 1. Default recursive search respects .gitignore: only the visible
#    file's match is reported, the ignored file is skipped.
printf '%s\n' "$tmp/visible.txt:needle in visible file" > "$tmp/.expected"
check default_skips_ignored 0 needle "$tmp"

# 2. --no-ignore searches the ignored file too: both files' matches,
#    in sorted path order (ignored.txt < visible.txt).
printf '%s\n' \
    "$tmp/ignored.txt:needle in ignored file" \
    "$tmp/ignored.txt:second needle in ignored file" \
    "$tmp/visible.txt:needle in visible file" \
    > "$tmp/.expected"
check no_ignore_searches_ignored 0 --no-ignore needle "$tmp"

# 3. Same with -n: path:line:text for the ignored file as well.
printf '%s\n' \
    "$tmp/ignored.txt:1:needle in ignored file" \
    "$tmp/ignored.txt:2:second needle in ignored file" \
    "$tmp/visible.txt:1:needle in visible file" \
    > "$tmp/.expected"
check no_ignore_line_numbers 0 --no-ignore -n needle "$tmp"

# 4. Same with -c: one path:count line per matching file, including
#    the ignored file's count of 2.
printf '%s\n' \
    "$tmp/ignored.txt:2" \
    "$tmp/visible.txt:1" \
    > "$tmp/.expected"
check no_ignore_count 0 --no-ignore -c needle "$tmp"

# 5. Same with -l: matching paths only, once per file, including the
#    ignored file's path.
printf '%s\n' \
    "$tmp/ignored.txt" \
    "$tmp/visible.txt" \
    > "$tmp/.expected"
check no_ignore_files_with_matches 0 --no-ignore -l needle "$tmp"

# 6. A phrase occurring only in the ignored file: a default search
#    finds nothing (empty stdout, exit 1).
: > "$tmp/.expected"
check default_ignored_only_no_match 1 'second needle in ignored file' "$tmp"

# 7. The same phrase with --no-ignore is found in the ignored file.
printf '%s\n' \
    "$tmp/ignored.txt:second needle in ignored file" \
    > "$tmp/.expected"
check no_ignore_ignored_only_match 0 --no-ignore 'second needle in ignored file' "$tmp"

# 8. --no-ignore with no match anywhere: empty stdout, exit 1.
: > "$tmp/.expected"
check no_ignore_no_match 1 --no-ignore zzz_no_such_word_zzz "$tmp"

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
