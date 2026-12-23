#!/bin/sh
# verify_step22.sh -- Step 22 gate: ignore-probe listing mask,
# paths adopt + size cache, pair-scan early-skip gate,
# first-byte-set SIMD.
set -u
unset RIPGREP_CONFIG_PATH
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step22.XXXXXX") || { echo "VERIFY STEP22 0/1"; exit 1; }
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
cd "$tmp" || exit 1
pass=0; fail=0
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_step22/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step22/$_name: exit $_code (want $_want)"
        echo "--- expected ---"; cat "$tmp/exp"
        echo "--- actual ---"; cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}
check version 0 'pirbaba-ripgrep 0.25.0 (Step 25)\n' --version

# Ignore mask: nested precedence, .gitignore without .git,
# .git as file (worktree), --no-ignore.
mkdir -p proj/sub proj2 proj/.git
printf 'needle a\n' >proj/a.txt
printf 'needle b\n' >proj/b.log
printf 'needle c\n' >proj/sub/c.log
printf '*.log\n' >proj/.gitignore
printf '!c.log\n' >proj/sub/.ignore
check ignore_nested 0 'proj/a.txt:needle a\nproj/sub/c.log:needle c\n' needle proj
check ignore_no_ignore 0 'proj/a.txt:needle a\nproj/b.log:needle b\nproj/sub/c.log:needle c\n' --no-ignore needle proj
printf 'needle x\n' >proj2/x.txt
printf 'needle y\n' >proj2/y.log
printf '*.log\n' >proj2/.gitignore
check gitignore_no_git 0 'proj2/x.txt:needle x\nproj2/y.log:needle y\n' needle proj2
check gitignore_no_require 0 'proj2/x.txt:needle x\n' --no-require-git needle proj2
printf 'gitdir: elsewhere\n' >proj2/.git
check gitignore_git_file 0 'proj2/x.txt:needle x\n' needle proj2

# Adopt + size cache: many files auto/j1/j4 identity, sort+auto,
# explicit files, empty files.
mkdir -p many
i=1
while [ "$i" -le 40 ]; do
    printf 'line one\nneedle %s\nline three\n' "$i" >"many/f$i.txt"
    i=$((i + 1))
done
printf '' >many/empty.txt
"$PRG" -j 1 needle many >j1.out 2>j1.err; a=$?
"$PRG" needle many >auto.out 2>auto.err; b=$?
"$PRG" -j 4 needle many >j4.out 2>j4.err; c=$?
if [ "$a" -eq 0 ] && [ "$b" -eq 0 ] && [ "$c" -eq 0 ] && cmp -s j1.out auto.out && cmp -s j1.out j4.out && [ "$(wc -l <j1.out)" -eq 40 ]; then
    echo "PASS verify_step22/adopt_many_auto"; pass=$((pass + 1))
else
    echo "FAIL verify_step22/adopt_many_auto: j1=$a auto=$b j4=$c"; fail=$((fail + 1))
fi
"$PRG" --sort path needle many >sort.out 2>sort.err; a=$?
if [ "$a" -eq 0 ] && cmp -s j1.out sort.out; then
    echo "PASS verify_step22/sort_auto_cache"; pass=$((pass + 1))
else
    echo "FAIL verify_step22/sort_auto_cache: exit $a"; cat sort.err; fail=$((fail + 1))
fi
check explicit_many 0 'many/f7.txt:needle 7\nmany/f9.txt:needle 9\n' needle many/f7.txt many/f9.txt
check max_filesize_walk 0 'many/f7.txt:needle 7\n' --max-filesize 1K needle many/f7.txt
ln -s ../many/f7.txt many/link.txt
check symlink_follow_walk 0 'many/link.txt:needle 7\n' --follow -g 'link.txt' needle many

# Pair-scan gate: len >= 8192, d-dense, needle at boundary-ish
# positions and absent.
awk 'BEGIN { for (i = 0; i < 900; i++) printf "dddddddddd "; print "xx needle yy";
             for (i = 0; i < 900; i++) printf "dl dl dl dl "; print "needle end" }' >big.txt
check pair_scan_big 1 '' -F -c needlx big.txt
"$PRG" -F -c needle big.txt >big.out 2>big.err; a=$?
if [ "$a" -eq 0 ] && grep -qx 'big.txt:2' big.out; then
    echo "PASS verify_step22/pair_scan_count"; pass=$((pass + 1))
else
    echo "FAIL verify_step22/pair_scan_count: exit $a"; cat big.out big.err; fail=$((fail + 1))
fi
awk 'BEGIN { s=""; for (i = 0; i < 8190; i++) s = s "d"; print s "needle" }' >edge.txt
check pair_scan_edge 0 'edge.txt:1\n' -F -c needle edge.txt

# First-byte-set SIMD: alternation/class on long lines.
awk 'BEGIN { for (i = 0; i < 200; i++) printf "xxxxxxxxxx "; print "cat here";
             for (i = 0; i < 200; i++) printf "yyyyyyyyyy "; print "dog there";
             for (i = 0; i < 200; i++) printf "zzzzzzzzzz "; print "bird" }' >alt.txt
check first_set_alt 0 'alt.txt:3\n' -c 'cat|dog|bird' alt.txt
check first_set_class 0 'alt.txt:1\n' -c '[cd]a[gt]' alt.txt
check first_set_nomatch 1 '' -c 'qqq|www' alt.txt
check first_set_digit 1 'alt.txt:0\n' -c --include-zero '[0-9]+' alt.txt

total=$((pass + fail))
echo "VERIFY STEP22 $pass/$total"
[ "$fail" -eq 0 ]
