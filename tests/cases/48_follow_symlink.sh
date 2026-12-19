#!/bin/sh
# Case 48: recursive search skips symlinks by default; --follow follows them.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Fixtures are created in a temporary directory: the symlink targets live
# outside the searched tree, so a default recursive search can only find
# the regular file, while --follow must also find the file reached through
# a symlinked file and the file reached through a symlinked directory.
# Output format: path:text without -n, path:line:text with -n,
#                path:count with -c, path only with -l.
# Exit codes: 0 = match, 1 = no match, 2 = error.
# Skips gracefully (exit 0) if symlinks cannot be created.

CASE="48_follow_symlink"
PRG=${PRG:-./pirbaba-ripgrep}
fail=0

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM

mkdir -p "$tmp/tree" "$tmp/outside_dir" || exit 1

printf '%s\n' 'filler regular' 'regular needle' > "$tmp/tree/regular.txt"
printf '%s\n' 'filler file' 'symlink file needle' > "$tmp/outside_file.txt"
printf '%s\n' 'filler dir' 'symlink dir needle' > "$tmp/outside_dir/inside.txt"

if ! ln -s "$tmp/outside_file.txt" "$tmp/tree/link_file" 2>/dev/null ||
   ! ln -s "$tmp/outside_dir" "$tmp/tree/link_dir" 2>/dev/null ||
   [ ! -L "$tmp/tree/link_file" ] ||
   [ ! -L "$tmp/tree/link_dir" ]; then
    echo "SKIP $CASE: cannot create symlinks"
    exit 0
fi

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

# 1. Default recursive search: both symlinks are skipped, only the
#    regular file in the tree is reported.
check default_needle 0 needle "$tmp/tree" <<EOF
$tmp/tree/regular.txt:regular needle
EOF

# 2. Default: the phrase reachable only through the symlinked file
#    is not found.
check default_symlink_file_skipped 1 "symlink file needle" "$tmp/tree" <<'EOF'
EOF

# 3. Default: the phrase reachable only through the symlinked
#    directory is not found.
check default_symlink_dir_skipped 1 "symlink dir needle" "$tmp/tree" <<'EOF'
EOF

# 4. Default with -l: only the regular file's path is listed.
check default_needle_l 0 -l needle "$tmp/tree" <<EOF
$tmp/tree/regular.txt
EOF

# 5. --follow: the symlinked file and the file inside the symlinked
#    directory are searched too, in sorted path order
#    (link_dir/inside.txt < link_file < regular.txt), reported under
#    the symlink paths, not the target paths.
check follow_needle 0 --follow needle "$tmp/tree" <<EOF
$tmp/tree/link_dir/inside.txt:symlink dir needle
$tmp/tree/link_file:symlink file needle
$tmp/tree/regular.txt:regular needle
EOF

# 6. --follow finds the phrase behind the symlinked file.
check follow_symlink_file 0 --follow "symlink file needle" "$tmp/tree" <<EOF
$tmp/tree/link_file:symlink file needle
EOF

# 7. --follow finds the phrase behind the symlinked directory.
check follow_symlink_dir 0 --follow "symlink dir needle" "$tmp/tree" <<EOF
$tmp/tree/link_dir/inside.txt:symlink dir needle
EOF

# 8. --follow with -n: path:line:text through both symlinks.
check follow_needle_n 0 --follow -n needle "$tmp/tree" <<EOF
$tmp/tree/link_dir/inside.txt:2:symlink dir needle
$tmp/tree/link_file:2:symlink file needle
$tmp/tree/regular.txt:2:regular needle
EOF

# 9. --follow with -l: all three matching paths, sorted.
check follow_needle_l 0 --follow -l needle "$tmp/tree" <<EOF
$tmp/tree/link_dir/inside.txt
$tmp/tree/link_file
$tmp/tree/regular.txt
EOF

# 10. --follow with -c: one count line per matching file, sorted.
check follow_needle_c 0 --follow -c needle "$tmp/tree" <<EOF
$tmp/tree/link_dir/inside.txt:1
$tmp/tree/link_file:1
$tmp/tree/regular.txt:1
EOF

# 11. --follow with no match anywhere: empty stdout, exit 1.
check follow_no_match 1 --follow zzz_no_such_word "$tmp/tree" <<'EOF'
EOF

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
