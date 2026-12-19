#!/bin/sh
# Case 43: .gitignore negation re-includes a file matched by an
# earlier ignore pattern.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Fixture is built in a mktemp directory (no corpus files):
#   .gitignore containing exactly:
#       *.log
#       !keep.log
#   keep.log      re-included by the negation: must be searched
#   drop.log      matched by *.log only: must be skipped
#   keep2.log     negation names keep.log exactly: must be skipped
#   keep.log.bak  not matched by *.log: must be searched
#   plain.txt     not matched by any rule: must be searched
#   sub/keep.log  slashless rules apply at any depth: searched
#   sub/drop.log  slashless rules apply at any depth: skipped
# An empty .git directory marks the fixture as a git repository, as
# ripgrep only honours .gitignore inside one; the directory itself
# is hidden and must never be searched.
# A second fixture reverses the rule order (!keep.log before *.log):
# the last matching pattern decides, so keep.log is ignored there.
# Output format: path:text without -n, path:line:text with -n,
#                path:count with -c, path only with -l.
# Paths are printed exactly as given, results in sorted path order.
# Exit codes: 0 = match, 1 = no match, 2 = error.

CASE="43_gitignore_negation"
PRG=${PRG:-./pirbaba-ripgrep}

tmp=$(mktemp -d) || exit 1
tmp2=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp" "$tmp2"' EXIT INT TERM

fail=0

# check <name> <expected-exit> <args...>  with expected stdout on stdin (heredoc)
check() {
    name=$1
    want_code=$2
    shift 2
    cat > "$tmp/.expected"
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

mkdir "$tmp/.git" "$tmp/sub" || exit 1
printf '%s\n' '*.log' '!keep.log' > "$tmp/.gitignore"
printf '%s\n' 'needle in keep log' 'filler keep' 'second needle keep' \
    > "$tmp/keep.log"
printf '%s\n' 'needle in drop log' 'drop_only_token here' \
    > "$tmp/drop.log"
printf '%s\n' 'needle in keep2 log' > "$tmp/keep2.log"
printf '%s\n' 'needle in keep backup' > "$tmp/keep.log.bak"
printf '%s\n' 'needle in plain' > "$tmp/plain.txt"
printf '%s\n' 'filler sub keep' 'needle in sub keep' \
    > "$tmp/sub/keep.log"
printf '%s\n' 'needle in sub drop' > "$tmp/sub/drop.log"

# 1. Recursive search: keep.log is re-included by !keep.log at the
#    top level and in sub/; drop.log, keep2.log and sub/drop.log
#    stay ignored. Sorted path order.
check recursive_negation 0 needle "$tmp" <<EOF
$tmp/keep.log:needle in keep log
$tmp/keep.log:second needle keep
$tmp/keep.log.bak:needle in keep backup
$tmp/plain.txt:needle in plain
$tmp/sub/keep.log:needle in sub keep
EOF

# 2. Same recursion with -n: path:line:text.
check recursive_negation_n 0 -n needle "$tmp" <<EOF
$tmp/keep.log:1:needle in keep log
$tmp/keep.log:3:second needle keep
$tmp/keep.log.bak:1:needle in keep backup
$tmp/plain.txt:1:needle in plain
$tmp/sub/keep.log:2:needle in sub keep
EOF

# 3. Same recursion with -l: matching paths only, sorted.
check recursive_negation_l 0 -l needle "$tmp" <<EOF
$tmp/keep.log
$tmp/keep.log.bak
$tmp/plain.txt
$tmp/sub/keep.log
EOF

# 4. Same recursion with -c: path:count per matching file, sorted.
check recursive_negation_c 0 -c needle "$tmp" <<EOF
$tmp/keep.log:2
$tmp/keep.log.bak:1
$tmp/plain.txt:1
$tmp/sub/keep.log:1
EOF

# 5. A token occurring only in ignored drop.log: empty stdout, exit 1.
check ignored_only_token 1 drop_only_token "$tmp" <<EOF
EOF

# 6. The negation is exact: keep2.log is not re-included, so its
#    unique word finds nothing recursively.
check negation_is_exact 1 keep2 "$tmp" <<EOF
EOF

# 7. Ignoring is a recursion rule, not a ban: an ignored file named
#    explicitly on the command line is searched normally.
check explicit_ignored_file 0 needle "$tmp/drop.log" <<EOF
$tmp/drop.log:needle in drop log
EOF

# 8. Same for the nested ignored file, with -n.
check explicit_ignored_nested_n 0 -n needle "$tmp/sub/drop.log" <<EOF
$tmp/sub/drop.log:1:needle in sub drop
EOF

# Second fixture: negation first, ignore second. The last matching
# pattern decides, so *.log wins and keep.log is ignored.
mkdir "$tmp2/.git" || exit 1
printf '%s\n' '!keep.log' '*.log' > "$tmp2/.gitignore"
printf '%s\n' 'needle in reversed keep' > "$tmp2/keep.log"
printf '%s\n' 'needle in reversed drop' > "$tmp2/drop.log"
printf '%s\n' 'needle in reversed plain' > "$tmp2/plain.txt"

# 9. Reversed order: only the unignored plain.txt matches.
check reversed_order_last_wins 0 needle "$tmp2" <<EOF
$tmp2/plain.txt:needle in reversed plain
EOF

# 10. Reversed order: keep.log's unique word finds nothing.
check reversed_order_keep_ignored 1 "reversed keep" "$tmp2" <<EOF
EOF

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
