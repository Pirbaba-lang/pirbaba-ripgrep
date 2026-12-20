#!/bin/sh
# verify_symlink.sh -- Step 6 symlink verification: follow /
# loop cases distinct from tests/cases/48_follow_symlink.sh
# (basic default vs --follow file+dir link, -n/-l/-c) and
# 49_symlink_loop.sh (self + ancestor loop, file once).
#
# Pins, beyond 48/49: -L short form and bundled -Ln,
# --follow/--no-follow last-one-wins in both orders, chain
# links (reported once per link path), absolute and outside
# links, duplicate file links (no file dedup: real + flink +
# chain1 + chain2 = 4 reports of the same line), explicit
# file/dir/chain link arguments searched without --follow,
# explicit broken link = exit 2 naming the path, --files
# with/without follow, diamond dir links visited-once
# (realdir + two links to it = exactly 1 inner report under
# --follow, whichever path wins the walk; this is the
# project contract in docs/step2/parity-hidden-follow.md and
# deliberately diverges from rg 14.1.0, which reports 3),
# hidden-name judging (hidden link skipped under --follow
# alone, searched with --hidden --follow; visible link to a
# hidden file searched under --follow alone; --hidden alone
# still does not follow), broken/self-ref/mutual-ELOOP/FIFO/
# empty-dir links silent by default and non-hanging under
# --follow, loop tree (self, parent, ancestor, subdir-self)
# reporting each real file exactly once in search, no-match
# and --files modes, and a link whose name/target contain
# spaces.
#
# Loop/broken-under-follow exit codes are allowed 0 (silently
# pruned, current walk) or 2 (error reported, rg parity, as
# 49 allows); stdout and termination are pinned exactly.
# Every invocation runs under a 10s timeout when available,
# so a looping or FIFO-opening walk fails instead of hanging.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_symlink.sh
#   sh scripts/verify_symlink.sh [/path/to/pirbaba-ripgrep]
# PRG defaults to ./pirbaba-ripgrep (caller's cwd).
# Exit: 0 all passed, 1 any failed / PRG missing, 2 usage.
# Last line is always:  VERIFY SYMLINK <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_symlink.sh [PRG]"
        exit 0 ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_symlink: too many arguments" >&2
    exit 2
fi
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;
    */*) PRG="$(pwd)/$PRG" ;;
    *) ;;
esac
case "$PRG" in
    */*) ok_bin() { [ -f "$PRG" ] && [ -x "$PRG" ]; } ;;
    *)   ok_bin() { command -v "$PRG" >/dev/null 2>&1; } ;;
esac
if ! ok_bin; then
    echo "FAIL verify_symlink: PRG binary not executable: $PRG" >&2
    echo "VERIFY SYMLINK 0/1"
    exit 1
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-symlink.XXXXXX") || {
    echo "VERIFY SYMLINK 0/1"; exit 1; }
tmp=$(CDPATH= cd -- "$tmp" && pwd) || { echo "VERIFY SYMLINK 0/1"; exit 1; }
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || { echo "VERIFY SYMLINK 0/1"; exit 1; }

# --- fixture ---------------------------------------------------
# A: clean follow tree; dir/file targets outside A so no
# diamond makes the winning path nondeterministic.
mkdir -p A outside_dir D/realdir H B/empty_dir P/L/sub \
    "S/dir with space" || exit 1
printf 'needle real\n'    > A/real.txt
printf 'needle outside\n' > outside.txt
printf 'needle inner\n'   > outside_dir/inner.txt
printf 'needle diamond\n' > D/realdir/inner.txt
printf 'needle hreal\n'   > H/real.txt
printf 'needle hidden\n'  > H/.hidden.txt
printf 'needle dirty\n'   > B/real.txt
printf 'needle loopfile\n' > P/L/file.txt
printf 'needle loopinner\n' > P/L/sub/inner.txt
printf 'needle space\n'   > "S/dir with space/space file.txt"

link() { ln -s "$1" "$2" || { echo "FAIL verify_symlink: ln -s $2" >&2
                              echo "VERIFY SYMLINK 0/1"; exit 1; }; }
link real.txt          A/flink.txt
link chain2.txt        A/chain1.txt
link real.txt          A/chain2.txt
link ../outside.txt    A/olink.txt
link "$tmp/outside.txt" A/abslink.txt
link ../outside_dir    A/dlink
link realdir           D/dlink1
link realdir           D/dlink2
link real.txt          H/.hlink.txt
link .hidden.txt       H/vlink.txt
link missing.txt       B/broken.txt
link self.txt          B/self.txt
link mut_b.txt         B/mut_a.txt
link mut_a.txt         B/mut_b.txt
link empty_dir         B/empty_link
link .                 P/L/self
link ..                P/L/parent
link ../..             P/L/sub/up
link .                 P/L/sub/self2
link 'dir with space/space file.txt' 'S/link with space.txt'
if command -v mkfifo >/dev/null 2>&1; then
    mkfifo B/fifo && link fifo B/fifo_link
fi

pass=0; fail=0
run_prg() {  # stdout->$tmp/out stderr->$tmp/err, sets code
    if command -v timeout >/dev/null 2>&1; then
        timeout 10 "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    else
        "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    fi
    code=$?
}
report_fail() {
    echo "FAIL verify_symlink/$1: exit $code, want $2"
    echo "--- expected stdout ---"; head -c 4096 "$tmp/exp"
    echo "--- actual stdout ---";   head -c 4096 "$tmp/out"
    echo "--- actual stderr ---";   head -c 4096 "$tmp/err"
    echo "--- end ---"
    fail=$((fail + 1))
}
exp_lines() { : >"$tmp/exp"; for _p in "$@"; do
    printf '%s\n' "$_p" >>"$tmp/exp"; done; }
# check <name> <want-exit> <args...>: sorted stdout == exp, stderr empty
check() {
    _name=$1; _want=$2; shift 2
    run_prg "$@"
    LC_ALL=C sort "$tmp/exp" >"$tmp/exp.s"
    LC_ALL=C sort "$tmp/out" >"$tmp/out.s"
    if [ "$code" -eq "$_want" ] && [ ! -s "$tmp/err" ] \
        && cmp -s "$tmp/exp.s" "$tmp/out.s"; then
        echo "PASS verify_symlink/$_name"; pass=$((pass + 1))
    else report_fail "$_name" "$_want"; fi
}
# check_allow <name> <exit-set e.g. 0,2> <args...>: sorted
# stdout == exp, exit in set, stderr unrestricted (loop/broken)
check_allow() {
    _name=$1; _set=$2; shift 2
    run_prg "$@"
    LC_ALL=C sort "$tmp/exp" >"$tmp/exp.s"
    LC_ALL=C sort "$tmp/out" >"$tmp/out.s"
    case ",$_set," in *",$code,"*) _ok=1 ;; *) _ok=0 ;; esac
    if [ "$_ok" -eq 1 ] && cmp -s "$tmp/exp.s" "$tmp/out.s"; then
        echo "PASS verify_symlink/$_name"; pass=$((pass + 1))
    else report_fail "$_name" "$_set"; fi
}
# check_count <name> <want-exit> <grep-pattern> <want-count> <args...>
check_count() {
    _name=$1; _want=$2; _pat=$3; _n=$4; shift 4
    run_prg "$@"
    _got=$(grep -c -- "$_pat" "$tmp/out" || true)
    printf 'count of %s == %s\n' "$_pat" "$_n" >"$tmp/exp"
    case ",$_want," in *",$code,"*) _ok=1 ;; *) _ok=0 ;; esac
    if [ "$_ok" -eq 1 ] && [ "$_got" -eq "$_n" ]; then
        echo "PASS verify_symlink/$_name"; pass=$((pass + 1))
    else report_fail "$_name" "$_want count=$_n got=$_got"; fi
}

A_FOLLOW='A/abslink.txt:needle outside
A/chain1.txt:needle real
A/chain2.txt:needle real
A/dlink/inner.txt:needle inner
A/flink.txt:needle real
A/olink.txt:needle outside
A/real.txt:needle real'
A_FILES='A/abslink.txt
A/chain1.txt
A/chain2.txt
A/dlink/inner.txt
A/flink.txt
A/olink.txt
A/real.txt'

# --- follow forms and last-one-wins ----------------------------
exp_lines 'A/real.txt:needle real'
check default_A 0 needle A
printf '%s\n' "$A_FOLLOW" >"$tmp/exp"
check follow_short_L 0 -L needle A
printf '%s\n' "$A_FOLLOW" >"$tmp/exp"
check follow_long 0 --follow needle A
exp_lines 'A/real.txt:needle real'
check follow_then_no_follow 0 --follow --no-follow needle A
printf '%s\n' "$A_FOLLOW" >"$tmp/exp"
check no_follow_then_follow 0 --no-follow --follow needle A
printf '%s\n' "$A_FOLLOW" | sed 's/:needle/:1:needle/' >"$tmp/exp"
check bundled_Ln 0 -Ln needle A
: >"$tmp/exp"
check follow_no_match_clean 1 --follow zzz_no_such_word A
# No file dedup: real + flink + chain1 + chain2 report the
# same line 4 times; outside/inner lines are the other 3.
check_count duplicate_file_links_count4 0 ':needle real$' 4 \
    --follow needle A
check_count follow_total_count7 0 '^A/' 7 --follow needle A

# --- --files -----------------------------------------------------
exp_lines A/real.txt
check files_default 0 --files A
printf '%s\n' "$A_FILES" >"$tmp/exp"
check files_follow 0 --files --follow A

# --- explicit link arguments (no --follow) -----------------------
exp_lines A/flink.txt
check explicit_file_link 0 -l needle A/flink.txt
exp_lines A/dlink/inner.txt
check explicit_dir_link 0 -l needle A/dlink
exp_lines A/chain1.txt
check explicit_chain_link 0 -l needle A/chain1.txt
# Explicit broken: exit 2, empty stdout, stderr names the path.
run_prg needle B/broken.txt
: >"$tmp/exp"
if [ "$code" -eq 2 ] && [ ! -s "$tmp/out" ] \
    && grep -F -q 'B/broken.txt' "$tmp/err"; then
    echo "PASS verify_symlink/explicit_broken_error"
    pass=$((pass + 1))
else report_fail explicit_broken_error 2; fi

# --- diamond: dir visited-once under follow ----------------------
exp_lines 'D/realdir/inner.txt:needle diamond'
check diamond_default 0 needle D
check_count diamond_follow_count1 0 'needle diamond' 1 \
    --follow needle D
check_count diamond_files_follow_count1 0 'inner\.txt$' 1 \
    --files --follow D

# --- hidden-name judging -----------------------------------------
exp_lines 'H/real.txt:needle hreal' 'H/vlink.txt:needle hidden'
check hidden_follow 0 --follow needle H
exp_lines 'H/.hidden.txt:needle hidden' 'H/.hlink.txt:needle hreal' \
    'H/real.txt:needle hreal' 'H/vlink.txt:needle hidden'
check hidden_follow_hidden 0 --hidden --follow needle H
exp_lines 'H/.hidden.txt:needle hidden' 'H/real.txt:needle hreal'
check hidden_only_no_follow 0 --hidden needle H

# --- dirty links: broken / ELOOP / FIFO / empty ------------------
exp_lines 'B/real.txt:needle dirty'
check dirty_default_silent 0 needle B
exp_lines 'B/real.txt:needle dirty'
check_allow dirty_follow_no_hang 0,2 --follow needle B

# --- loops ---------------------------------------------------------
# Searched from P so L/parent -> .. points at an ancestor (P)
# instead of escaping the fixture into the whole temp tree.
exp_lines 'P/L/file.txt:needle loopfile' 'P/L/sub/inner.txt:needle loopinner'
check loop_default 0 needle P
exp_lines 'P/L/file.txt:needle loopfile' 'P/L/sub/inner.txt:needle loopinner'
check_allow loop_follow_once 0,2 --follow needle P
: >"$tmp/exp"
check_allow loop_no_match 1,2 --follow zzz_no_such_word P
exp_lines P/L/file.txt P/L/sub/inner.txt
check_allow loop_files_follow 0,2 --files --follow P
check_count loop_follow_count2 0,2 'needle loop' 2 --follow needle P

# --- spaces --------------------------------------------------------
exp_lines 'S/dir with space/space file.txt:needle space' \
    'S/link with space.txt:needle space'
check space_follow 0 --follow needle S

total=$((pass + fail))
echo "VERIFY SYMLINK $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
