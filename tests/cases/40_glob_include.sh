#!/bin/sh
# 40_glob_include.sh - pirbaba-ripgrep Step 2 test case
# Run from the repo root with PRG set to the pirbaba-ripgrep binary.
# -g/--glob include filter: during recursive search of a directory,
# only files whose basename matches the glob are searched, at any
# depth. Here -g '*.txt' must search every .txt file in the tree
# (top level and nested) and must not search any .log file, even
# though the .log files contain the same pattern and are found when
# no glob is given (control sub-test below).
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c, path only with -l. Paths are printed in
# sorted order, prefixed with the directory argument as given.
# Exit codes: 0 = match, 1 = no match, 2 = error.
#
# Fixtures: built under $tmp/tree in a mktemp directory (never in
# tests/corpus/; the harness scratch files stay outside the tree so
# the no-glob control search cannot match its own expected output):
#   a.txt, sub/b.txt, sub/deep/c.txt     (needle + txtmarker lines)
#   a.log, sub/b.log, sub/deep/c.log     (needle + logmarker lines)
#   tricky.txt.log                       (needle + logmarker lines;
#                                         ends in .log, so '*.txt'
#                                         must NOT match it)

CASE="40_glob_include"

if [ -z "${PRG:-}" ]; then
    echo "FAIL $CASE: PRG is not set"
    exit 1
fi

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM
tree="$tmp/tree"

mkdir -p "$tree/sub/deep" || exit 1

printf '%s\n' 'needle in a txt' 'txtmarker a' > "$tree/a.txt"
printf '%s\n' 'needle in b txt' 'txtmarker b' > "$tree/sub/b.txt"
printf '%s\n' 'needle in c txt' 'txtmarker c' > "$tree/sub/deep/c.txt"
printf '%s\n' 'needle in a log' 'logmarker a' > "$tree/a.log"
printf '%s\n' 'needle in b log' 'logmarker b' > "$tree/sub/b.log"
printf '%s\n' 'needle in c log' 'logmarker c' > "$tree/sub/deep/c.log"
printf '%s\n' 'needle in tricky log' 'logmarker tricky' > "$tree/tricky.txt.log"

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

# Note: heredocs below are unquoted so $tree expands to the fixture
# tree; the fixture text contains no other '$', backtick, or
# backslash. Sorted path order: a.txt < sub/b.txt < sub/deep/c.txt
# and a.log < sub/b.log < sub/deep/c.log < tricky.txt.log.

# -g '*.txt' searches .txt files at every depth (top, sub/, sub/deep/)
# and excludes every .log file, including tricky.txt.log.
check glob_txt_needle 0 -g '*.txt' needle "$tree" <<EOF
$tree/a.txt:needle in a txt
$tree/sub/b.txt:needle in b txt
$tree/sub/deep/c.txt:needle in c txt
EOF

# Same include glob with -n: path:line:text, still .txt only, sorted.
check glob_txt_needle_n 0 -n -g '*.txt' needle "$tree" <<EOF
$tree/a.txt:1:needle in a txt
$tree/sub/b.txt:1:needle in b txt
$tree/sub/deep/c.txt:1:needle in c txt
EOF

# Same include glob with -l: matching .txt paths only, once per file.
check glob_txt_needle_l 0 -l -g '*.txt' needle "$tree" <<EOF
$tree/a.txt
$tree/sub/b.txt
$tree/sub/deep/c.txt
EOF

# Same include glob with -c: one path:count line per matching .txt
# file; the .log files contribute no count lines.
check glob_txt_needle_c 0 -c -g '*.txt' needle "$tree" <<EOF
$tree/a.txt:1
$tree/sub/b.txt:1
$tree/sub/deep/c.txt:1
EOF

# The txt-only marker is found through the glob at every depth.
check glob_txt_txtmarker 0 -g '*.txt' txtmarker "$tree" <<EOF
$tree/a.txt:txtmarker a
$tree/sub/b.txt:txtmarker b
$tree/sub/deep/c.txt:txtmarker c
EOF

# The log-only marker occurs only in .log files, so under
# -g '*.txt' there is nothing to find: empty stdout, exit 1.
check glob_txt_excludes_logmarker 1 -g '*.txt' logmarker "$tree" <<EOF
EOF

# Control: without any glob the same recursive search does find the
# logmarker lines, proving the .log files are searchable and their
# absence above is the glob filter at work, not a skip rule.
check no_glob_logmarker_control 0 logmarker "$tree" <<EOF
$tree/a.log:logmarker a
$tree/sub/b.log:logmarker b
$tree/sub/deep/c.log:logmarker c
$tree/tricky.txt.log:logmarker tricky
EOF

# The filter is the glob, not a hardcoded extension: -g '*.log'
# searches exactly the .log files (tricky.txt.log included) and
# excludes every .txt file.
check glob_log_needle 0 -g '*.log' needle "$tree" <<EOF
$tree/a.log:needle in a log
$tree/sub/b.log:needle in b log
$tree/sub/deep/c.log:needle in c log
$tree/tricky.txt.log:needle in tricky log
EOF

# An include glob that matches no file in the tree is a plain
# no-match (empty stdout, exit 1), not an error.
check glob_no_file_matches 1 -g '*.md' needle "$tree" <<EOF
EOF

# No match inside the included .txt files: empty stdout, exit 1.
check glob_txt_no_match 1 -g '*.txt' zzz_no_such_word "$tree" <<EOF
EOF

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
