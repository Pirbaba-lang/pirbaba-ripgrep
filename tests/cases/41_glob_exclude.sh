#!/bin/sh
# 41_glob_exclude.sh - pirbaba-ripgrep Step 2 test case
# Run from the repo root with PRG set to the pirbaba-ripgrep binary.
# -g/--glob exclude filter: a glob starting with '!' removes matching
# files from a recursive search of a directory, at any depth, while
# every non-matching file is still searched. Here -g '!*.log' must
# search the .txt and .md files in the tree (top level and nested)
# and must not search any .log file, even though the .log files
# contain the same pattern and are found when no glob is given
# (control sub-test below). Unlike an include glob such as
# -g '*.txt' (case 40), an exclude glob does not restrict the search
# to one extension: readme.md and notes.log.txt are searched too.
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c, path only with -l. Paths are printed in
# sorted order, prefixed with the directory argument as given.
# Exit codes: 0 = match, 1 = no match, 2 = error.
#
# Fixtures: built under $tmp/tree in a mktemp directory (never in
# tests/corpus/; the harness scratch files stay outside the tree so
# the no-glob control search cannot match its own expected output):
#   a.txt, sub/b.txt, sub/deep/c.txt     (needle + txtmarker lines)
#   readme.md                            (needle + mdmarker lines)
#   notes.log.txt                        (needle + notlogmarker lines;
#                                         ends in .txt, so '!*.log'
#                                         must NOT exclude it)
#   a.log, sub/b.log, sub/deep/c.log     (needle + logmarker lines)
#   tricky.txt.log                       (needle + logmarker lines;
#                                         ends in .log, so '!*.log'
#                                         must exclude it)

CASE="41_glob_exclude"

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
printf '%s\n' 'needle in readme md' 'mdmarker readme' > "$tree/readme.md"
printf '%s\n' 'needle in notes log txt' 'notlogmarker notes' > "$tree/notes.log.txt"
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
# backslash. Sorted path order of the files '!*.log' keeps:
# a.txt < notes.log.txt < readme.md < sub/b.txt < sub/deep/c.txt;
# of the .log files it removes:
# a.log < sub/b.log < sub/deep/c.log < tricky.txt.log.

# -g '!*.log' searches every non-.log file at every depth (top,
# sub/, sub/deep/), including readme.md and notes.log.txt, and
# excludes every .log file, including tricky.txt.log.
check glob_not_log_needle 0 -g '!*.log' needle "$tree" <<EOF
$tree/a.txt:needle in a txt
$tree/notes.log.txt:needle in notes log txt
$tree/readme.md:needle in readme md
$tree/sub/b.txt:needle in b txt
$tree/sub/deep/c.txt:needle in c txt
EOF

# Same exclude glob with -n: path:line:text, still no .log files,
# sorted.
check glob_not_log_needle_n 0 -n -g '!*.log' needle "$tree" <<EOF
$tree/a.txt:1:needle in a txt
$tree/notes.log.txt:1:needle in notes log txt
$tree/readme.md:1:needle in readme md
$tree/sub/b.txt:1:needle in b txt
$tree/sub/deep/c.txt:1:needle in c txt
EOF

# Same exclude glob with -l: matching non-.log paths only, once
# per file.
check glob_not_log_needle_l 0 -l -g '!*.log' needle "$tree" <<EOF
$tree/a.txt
$tree/notes.log.txt
$tree/readme.md
$tree/sub/b.txt
$tree/sub/deep/c.txt
EOF

# Same exclude glob with -c: one path:count line per matching
# non-.log file; the .log files contribute no count lines.
check glob_not_log_needle_c 0 -c -g '!*.log' needle "$tree" <<EOF
$tree/a.txt:1
$tree/notes.log.txt:1
$tree/readme.md:1
$tree/sub/b.txt:1
$tree/sub/deep/c.txt:1
EOF

# Markers in the kept files are found through the exclude glob:
# txtmarker at every depth, and the .md-only marker, proving the
# exclude glob is not an implicit '*.txt' include.
check glob_not_log_txtmarker 0 -g '!*.log' txtmarker "$tree" <<EOF
$tree/a.txt:txtmarker a
$tree/sub/b.txt:txtmarker b
$tree/sub/deep/c.txt:txtmarker c
EOF

check glob_not_log_mdmarker 0 -g '!*.log' mdmarker "$tree" <<EOF
$tree/readme.md:mdmarker readme
EOF

# notes.log.txt merely contains ".log" in its name; it ends in
# .txt, so '!*.log' keeps it and its marker is found.
check glob_not_log_notlogmarker 0 -g '!*.log' notlogmarker "$tree" <<EOF
$tree/notes.log.txt:notlogmarker notes
EOF

# The long form --glob takes the same '!'-prefixed exclude glob.
check glob_long_not_log_mdmarker 0 --glob '!*.log' mdmarker "$tree" <<EOF
$tree/readme.md:mdmarker readme
EOF

# The log-only marker occurs only in .log files, so under
# -g '!*.log' there is nothing to find: empty stdout, exit 1.
check glob_not_log_excludes_logmarker 1 -g '!*.log' '^logmarker' "$tree" <<EOF
EOF

# Control: without any glob the same recursive search does find the
# logmarker lines, proving the .log files are searchable and their
# absence above is the exclude glob at work, not a skip rule.
check no_glob_logmarker_control 0 '^logmarker' "$tree" <<EOF
$tree/a.log:logmarker a
$tree/sub/b.log:logmarker b
$tree/sub/deep/c.log:logmarker c
$tree/tricky.txt.log:logmarker tricky
EOF

# The filter is the glob, not a hardcoded extension: -g '!*.txt'
# excludes exactly the .txt files (notes.log.txt included) and
# searches the .log files and readme.md.
check glob_not_txt_needle 0 -g '!*.txt' needle "$tree" <<EOF
$tree/a.log:needle in a log
$tree/readme.md:needle in readme md
$tree/sub/b.log:needle in b log
$tree/sub/deep/c.log:needle in c log
$tree/tricky.txt.log:needle in tricky log
EOF

# No match inside the kept files: empty stdout, exit 1.
check glob_not_log_no_match 1 -g '!*.log' zzz_no_such_word "$tree" <<EOF
EOF

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
