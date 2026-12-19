#!/bin/sh
# 42_gitignore.sh - pirbaba-ripgrep Step 2 test case
# Run from the repo root with PRG set to the pirbaba-ripgrep binary.
# A recursive search respects the .gitignore in the searched tree:
# "*.log" ignores log files at any depth and "build/" ignores every
# directory named build (and everything under it), while files that
# merely resemble those patterns (notes.log.txt, src/build.txt) and
# ordinary files in nested directories are still searched.
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c, path only with -l. Paths are printed in
# sorted order, prefixed with the directory argument as given.
# Exit codes: 0 = match, 1 = no match, 2 = error.
#
# NOTE: upstream rg only honours .gitignore inside a git repository
# (unless --no-require-git is passed). This clone deliberately
# respects .gitignore regardless of any .git directory, so the
# fixture below intentionally has NO .git directory and no git
# repository is created. Do not "fix" this case to match rg here.
#
# Fixture (built in a temp dir, removed on exit):
#   tree/.gitignore            "*.log" and "build/"
#   tree/keep.txt              visible (needle on line 2)
#   tree/notes.log.txt         visible ("*.log" is a suffix rule)
#   tree/app.log               ignored by "*.log"
#   tree/src/keep.txt          visible
#   tree/src/build.txt         visible ("build/" is directories only)
#   tree/src/debug.log         ignored by "*.log" at depth
#   tree/src/nested/keep.txt   visible, deeply nested
#   tree/build/output.txt      ignored by "build/"
#   tree/build/deep/output.txt ignored under "build/"
#   tree/src/build/output.txt  ignored by "build/" at depth

CASE="42_gitignore"
PRG=${PRG:-./pirbaba-ripgrep}

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM

# The searched tree is a subdirectory of $tmp so the expected/actual
# capture files below are never inside the searched tree.
root="$tmp/tree"
mkdir -p "$root/src/nested" "$root/build/deep" "$root/src/build" || exit 1

printf '%s\n' '*.log' 'build/' > "$root/.gitignore"

printf '%s\n' 'plain filler line' 'needle visible keep' > "$root/keep.txt"
printf '%s\n' 'needle visible notes' > "$root/notes.log.txt"
printf '%s\n' 'needle ignored log top' > "$root/app.log"
printf '%s\n' 'needle visible src' > "$root/src/keep.txt"
printf '%s\n' 'needle visible buildfile' > "$root/src/build.txt"
printf '%s\n' 'needle ignored log src' > "$root/src/debug.log"
printf '%s\n' 'needle visible nested' > "$root/src/nested/keep.txt"
printf '%s\n' 'needle ignored build top' > "$root/build/output.txt"
printf '%s\n' 'needle ignored build deep' > "$root/build/deep/output.txt"
printf '%s\n' 'needle ignored build nested' > "$root/src/build/output.txt"

fail=0

# check <name> <expected-exit> <args...>  with expected stdout on stdin
# (heredoc; $root expands, so the delimiter is unquoted). Stdout is
# compared byte-for-byte with cmp, including the trailing newline.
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

# Recursive search: only the visible files report, in sorted path
# order. app.log, src/debug.log and everything under either build/
# directory also contain "needle" but must be skipped.
check gitignore_needle 0 needle "$root" <<EOF
$root/keep.txt:needle visible keep
$root/notes.log.txt:needle visible notes
$root/src/build.txt:needle visible buildfile
$root/src/keep.txt:needle visible src
$root/src/nested/keep.txt:needle visible nested
EOF

# Same recursive search with -n: path:line:text, still sorted, and
# keep.txt reports line 2 (after its filler line).
check gitignore_needle_n 0 -n needle "$root" <<EOF
$root/keep.txt:2:needle visible keep
$root/notes.log.txt:1:needle visible notes
$root/src/build.txt:1:needle visible buildfile
$root/src/keep.txt:1:needle visible src
$root/src/nested/keep.txt:1:needle visible nested
EOF

# Recursive search with -l: visible matching paths only, once each.
check gitignore_needle_l 0 -l needle "$root" <<EOF
$root/keep.txt
$root/notes.log.txt
$root/src/build.txt
$root/src/keep.txt
$root/src/nested/keep.txt
EOF

# Recursive search with -c: one path:count line per visible file;
# ignored files contribute no count line at all.
check gitignore_needle_c 0 -c needle "$root" <<EOF
$root/keep.txt:1
$root/notes.log.txt:1
$root/src/build.txt:1
$root/src/keep.txt:1
$root/src/nested/keep.txt:1
EOF

# "*.log" in isolation: "ignored log" occurs only in app.log and
# src/debug.log, so a recursive search finds nothing: exit 1.
check gitignore_log_only 1 "ignored log" "$root" <<EOF
EOF

# "build/" in isolation: "ignored build" occurs only under the two
# build/ directories, so a recursive search finds nothing: exit 1.
check gitignore_build_only 1 "ignored build" "$root" <<EOF
EOF

# No match anywhere in the tree: empty stdout, exit 1.
check gitignore_no_match 1 zzz_no_such_word "$root" <<EOF
EOF

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
