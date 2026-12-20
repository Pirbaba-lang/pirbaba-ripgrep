#!/bin/sh
# verify_binary.sh -- Step 6 binary-file and hidden-file verification.
#
# Binary: an explicit binary file (NUL in the detection window)
# prints the rg notice 'binary file matches (found "\0" byte
# around offset N)' instead of raw lines -- with -H prefixed
# 'path: ', without -H bare, and likewise under -n/-o (no line
# number / match text leaks). -l lists the path, -c and
# --count-matches still count every matching line (incl. lines
# after the NUL), -a/--text prints the raw lines byte-for-byte,
# --binary keeps the notice, and no match is empty stdout exit 1
# (also under -c). Stdin gets the same notice / -a treatment.
# In recursion binary files are skipped by default, --binary
# surfaces the notice (and full -c counts), -a/--text searches
# them as text; a tree whose only match is binary flips
# exit 1 -> 0 under --binary/-a.
#
# Hidden: recursion skips hidden files and hidden directories
# (incl. a hidden file inside a visible subdir and inside a
# hidden dir) by default; --hidden includes them, --no-hidden
# after --hidden restores the default (last flag wins, both
# orders pinned), and -l/-c/--files follow the same selection
# (binary files are listed by --files but not searched).
# Explicitly named hidden files/directories are searched
# without --hidden, though hidden entries inside an explicit
# hidden directory still need it. One documented subset
# divergence from rg is pinned as-is (docs/PARITY.md): .git
# needs --hidden AND --no-ignore here, where rg shows it
# under --hidden alone.
#
# Expected stdout is hardcoded per case (cross-checked against
# rg 14.1.0); no oracle is needed at run time. Recursive
# multi-file output is compared sorted (walk order unpinned);
# explicit-file and stdin output is compared byte-for-byte.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_binary.sh
#   sh scripts/verify_binary.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# Exit 0 match / 1 no match; stderr must stay empty.
# RIPGREP_CONFIG_PATH is unset so a caller's config cannot
# change what is measured.
#
# Exit status: 0 = all cases passed, 1 = any case failed or
# binary missing/not executable, 2 = usage error. Last lines:
#   verify_binary: binary <p>/<t> hidden <p>/<t>
#   VERIFY BINARY <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_binary.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_binary: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_binary.sh [PRG]" >&2
    exit 2
fi
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;                       # absolute: keep as is
    */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
    *) ;;                        # bare name: PATH lookup
esac
case "$PRG" in
    */*)
        if [ ! -f "$PRG" ] || [ ! -x "$PRG" ]; then
            echo "FAIL verify_binary: PRG binary not executable: $PRG" >&2
            echo "verify_binary: binary 0/0 hidden 0/0"
            echo "VERIFY BINARY 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_binary: PRG binary not found: $PRG" >&2
            echo "verify_binary: binary 0/0 hidden 0/0"
            echo "VERIFY BINARY 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-binary.XXXXXX") || {
    echo "FAIL verify_binary: cannot create temp dir" >&2
    echo "VERIFY BINARY 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_binary: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY BINARY 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || exit 1

# --- fixtures ---------------------------------------------------------------
# Explicit binary files: needle before the NUL (offset 13), after
# it (offset 4), and NUL first (offset 0); two matching lines in
# bin_before.bin so -c/--count-matches must report 2.
printf 'needle before\0tail\nsecond needle\n' >bin_before.bin
printf 'head\0needle after\n' >bin_after.bin
printf '\0needle first\n' >bin_first.bin
printf 'needle stdin\0x\nneedle stdin two\n' >stdin.bin

# Mixed tree: 2 visible, 4 hidden, .git, 1 binary (2 needle lines).
mkdir -p tree/sub tree/.hdir tree/.git onlybin onlyhid
printf 'needle vis\n' >tree/vis.txt
printf 'needle vis inner\n' >tree/sub/vis_inner.txt
printf 'needle hid\n' >tree/.hid.txt
printf 'needle hdir\n' >tree/.hdir/in.txt
printf 'needle hinner\n' >tree/.hdir/.inner.txt
printf 'needle sub hid\n' >tree/sub/.inner.txt
printf 'needle git\n' >tree/.git/config
printf 'needle bin\0x\nneedle bin2\n' >tree/data.bin

printf 'needle bin\0x\n' >onlybin/data.bin
printf 'plain\n' >onlybin/vis.txt
printf 'needle only hid\n' >onlyhid/.hid.txt
printf 'plain\n' >onlyhid/vis.txt

# Raw-byte expectations for -a/--text (cannot ride a heredoc).
printf 'bin_before.bin:needle before\0tail\nbin_before.bin:second needle\n' >exp_raw_explicit
printf 'needle stdin\0x\nneedle stdin two\n' >exp_raw_stdin
printf 'onlybin/data.bin:needle bin\0x\n' >exp_raw_onlybin
printf 'tree/data.bin:needle bin\0x\ntree/data.bin:needle bin2\ntree/vis.txt:needle vis\ntree/sub/vis_inner.txt:needle vis inner\n' >exp_raw_tree

# --- harness ----------------------------------------------------------------
pass=0 fail=0
b_pass=0 b_total=0 h_pass=0 h_total=0
section=binary

# run_case <name> <want-exit> <exp-file> <input-file> <sorted:0|1> <args...>
run_case() {
    _name=$1 _want=$2 _exp=$3 _in=$4 _sorted=$5
    shift 5
    "$PRG" "$@" >actual.out 2>actual.err <"$_in"
    _code=$?
    if [ "$_sorted" -eq 1 ]; then
        LC_ALL=C sort "$_exp" >exp.norm
        LC_ALL=C sort actual.out >actual.norm
    else
        cp "$_exp" exp.norm
        cp actual.out actual.norm
    fi
    if [ "$section" = binary ]; then b_total=$((b_total + 1)); else h_total=$((h_total + 1)); fi
    if [ "$_code" -eq "$_want" ] && [ ! -s actual.err ] && cmp -s exp.norm actual.norm; then
        pass=$((pass + 1))
        if [ "$section" = binary ]; then b_pass=$((b_pass + 1)); else h_pass=$((h_pass + 1)); fi
        printf 'ok %d - %s: %s\n' $((pass + fail)) "$section" "$_name"
    else
        fail=$((fail + 1))
        printf 'not ok %d - %s: %s (exit %s, want %s)\n' \
            $((pass + fail)) "$section" "$_name" "$_code" "$_want"
        diff -au exp.norm actual.norm 2>/dev/null | head -c 2048 >&2
        [ -s actual.err ] && { echo '--- stderr ---' >&2; head -c 1024 actual.err >&2; }
    fi
}
# check <name> <want-exit> <args...>  with expected stdout on stdin (heredoc)
check()   { _n=$1; _w=$2; shift 2; cat >expected.out; run_case "$_n" "$_w" expected.out /dev/null 0 "$@"; }
check_s() { _n=$1; _w=$2; shift 2; cat >expected.out; run_case "$_n" "$_w" expected.out /dev/null 1 "$@"; }

# --- binary: explicit file --------------------------------------------------
section=binary
check 'explicit -H notice, needle before NUL' 0 -H needle bin_before.bin <<'EOF'
bin_before.bin: binary file matches (found "\0" byte around offset 13)
EOF
check 'explicit no -H, bare notice' 0 needle bin_before.bin <<'EOF'
binary file matches (found "\0" byte around offset 13)
EOF
check 'explicit -n -H still notice, no lineno' 0 -n -H needle bin_before.bin <<'EOF'
bin_before.bin: binary file matches (found "\0" byte around offset 13)
EOF
check 'explicit -o still notice, no match text' 0 -o -H needle bin_before.bin <<'EOF'
bin_before.bin: binary file matches (found "\0" byte around offset 13)
EOF
check 'explicit notice, needle after NUL' 0 -H needle bin_after.bin <<'EOF'
bin_after.bin: binary file matches (found "\0" byte around offset 4)
EOF
check 'explicit notice, NUL first' 0 -H needle bin_first.bin <<'EOF'
bin_first.bin: binary file matches (found "\0" byte around offset 0)
EOF
check 'explicit --binary keeps notice' 0 --binary -H needle bin_before.bin <<'EOF'
bin_before.bin: binary file matches (found "\0" byte around offset 13)
EOF
check 'explicit -l lists path' 0 -l needle bin_before.bin <<'EOF'
bin_before.bin
EOF
check 'explicit -c counts both lines' 0 -c -H needle bin_before.bin <<'EOF'
bin_before.bin:2
EOF
check 'explicit --count-matches counts both' 0 --count-matches -H needle bin_before.bin <<'EOF'
bin_before.bin:2
EOF
run_case 'explicit -a prints raw lines' 0 exp_raw_explicit /dev/null 0 -a -H needle bin_before.bin
run_case 'explicit --text prints raw lines' 0 exp_raw_explicit /dev/null 0 --text -H needle bin_before.bin
check 'explicit no match, no notice' 1 -H zzz_no_such_needle bin_before.bin <<'EOF'
EOF
check 'explicit -c no match prints nothing' 1 -c -H zzz_no_such_needle bin_before.bin <<'EOF'
EOF

# --- binary: stdin ------------------------------------------------------------
printf 'binary file matches (found "\\0" byte around offset 12)\n' >exp_stdin_notice
run_case 'stdin notice' 0 exp_stdin_notice stdin.bin 0 needle
run_case 'stdin -a prints raw lines' 0 exp_raw_stdin stdin.bin 0 -a needle
printf '2\n' >exp_stdin_count
run_case 'stdin -c counts both lines' 0 exp_stdin_count stdin.bin 0 -c needle
: >exp_empty
run_case 'stdin no match' 1 exp_empty stdin.bin 0 zzz_no_such_needle

# --- binary: recursion --------------------------------------------------------
check_s 'recursive default skips binary' 0 needle tree <<'EOF'
tree/sub/vis_inner.txt:needle vis inner
tree/vis.txt:needle vis
EOF
check_s 'recursive --binary surfaces notice' 0 --binary needle tree <<'EOF'
tree/data.bin: binary file matches (found "\0" byte around offset 10)
tree/sub/vis_inner.txt:needle vis inner
tree/vis.txt:needle vis
EOF
check_s 'recursive --binary -c full counts' 0 --binary -c needle tree <<'EOF'
tree/data.bin:2
tree/sub/vis_inner.txt:1
tree/vis.txt:1
EOF
check_s 'recursive --binary -l' 0 --binary -l needle tree <<'EOF'
tree/data.bin
tree/sub/vis_inner.txt
tree/vis.txt
EOF
run_case 'recursive -a searches binary as text' 0 exp_raw_tree /dev/null 1 -a needle tree
run_case 'recursive --text searches binary as text' 0 exp_raw_tree /dev/null 1 --text needle tree
check 'only-binary tree default: no match' 1 needle onlybin <<'EOF'
EOF
check 'only-binary tree --binary: notice' 0 --binary needle onlybin <<'EOF'
onlybin/data.bin: binary file matches (found "\0" byte around offset 10)
EOF
run_case 'only-binary tree -a: raw line' 0 exp_raw_onlybin /dev/null 0 -a needle onlybin

# --- hidden -------------------------------------------------------------------
section=hidden
check_s 'default recursion skips hidden file+dir' 0 needle tree <<'EOF'
tree/sub/vis_inner.txt:needle vis inner
tree/vis.txt:needle vis
EOF
check_s '--hidden includes hidden, not .git/binary' 0 --hidden needle tree <<'EOF'
tree/.hdir/.inner.txt:needle hinner
tree/.hdir/in.txt:needle hdir
tree/.hid.txt:needle hid
tree/sub/.inner.txt:needle sub hid
tree/sub/vis_inner.txt:needle vis inner
tree/vis.txt:needle vis
EOF
check_s '--hidden --no-ignore adds .git' 0 --hidden --no-ignore needle tree <<'EOF'
tree/.git/config:needle git
tree/.hdir/.inner.txt:needle hinner
tree/.hdir/in.txt:needle hdir
tree/.hid.txt:needle hid
tree/sub/.inner.txt:needle sub hid
tree/sub/vis_inner.txt:needle vis inner
tree/vis.txt:needle vis
EOF
check_s '--hidden --no-ignore --binary adds notice' 0 --hidden --no-ignore --binary needle tree <<'EOF'
tree/.git/config:needle git
tree/.hdir/.inner.txt:needle hinner
tree/.hdir/in.txt:needle hdir
tree/.hid.txt:needle hid
tree/data.bin: binary file matches (found "\0" byte around offset 10)
tree/sub/.inner.txt:needle sub hid
tree/sub/vis_inner.txt:needle vis inner
tree/vis.txt:needle vis
EOF
check_s '--hidden then --no-hidden: default wins' 0 --hidden --no-hidden needle tree <<'EOF'
tree/sub/vis_inner.txt:needle vis inner
tree/vis.txt:needle vis
EOF
check_s '--no-hidden then --hidden: hidden wins' 0 --no-hidden --hidden needle tree <<'EOF'
tree/.hdir/.inner.txt:needle hinner
tree/.hdir/in.txt:needle hdir
tree/.hid.txt:needle hid
tree/sub/.inner.txt:needle sub hid
tree/sub/vis_inner.txt:needle vis inner
tree/vis.txt:needle vis
EOF
check 'explicit hidden file searched' 0 -H needle tree/.hid.txt <<'EOF'
tree/.hid.txt:needle hid
EOF
check 'explicit hidden dir searched, inner hidden skipped' 0 needle tree/.hdir <<'EOF'
tree/.hdir/in.txt:needle hdir
EOF
check_s 'explicit hidden dir with --hidden' 0 --hidden needle tree/.hdir <<'EOF'
tree/.hdir/.inner.txt:needle hinner
tree/.hdir/in.txt:needle hdir
EOF
check_s '--hidden -l' 0 --hidden -l needle tree <<'EOF'
tree/.hdir/.inner.txt
tree/.hdir/in.txt
tree/.hid.txt
tree/sub/.inner.txt
tree/sub/vis_inner.txt
tree/vis.txt
EOF
check_s '--hidden -c counts' 0 --hidden -c needle tree <<'EOF'
tree/.hdir/.inner.txt:1
tree/.hdir/in.txt:1
tree/.hid.txt:1
tree/sub/.inner.txt:1
tree/sub/vis_inner.txt:1
tree/vis.txt:1
EOF
check_s 'default -c counts visible only' 0 -c needle tree <<'EOF'
tree/sub/vis_inner.txt:1
tree/vis.txt:1
EOF
check 'only-hidden tree default: no match' 1 needle onlyhid <<'EOF'
EOF
check 'only-hidden tree --hidden: match' 0 --hidden needle onlyhid <<'EOF'
onlyhid/.hid.txt:needle only hid
EOF
check_s '--files lists binary, skips hidden' 0 --files tree <<'EOF'
tree/data.bin
tree/sub/vis_inner.txt
tree/vis.txt
EOF
check_s '--hidden --files lists hidden+binary, not .git' 0 --hidden --files tree <<'EOF'
tree/.hdir/.inner.txt
tree/.hdir/in.txt
tree/.hid.txt
tree/data.bin
tree/sub/.inner.txt
tree/sub/vis_inner.txt
tree/vis.txt
EOF
check_s '--hidden --no-ignore --files adds .git' 0 --hidden --no-ignore --files tree <<'EOF'
tree/.git/config
tree/.hdir/.inner.txt
tree/.hdir/in.txt
tree/.hid.txt
tree/data.bin
tree/sub/.inner.txt
tree/sub/vis_inner.txt
tree/vis.txt
EOF

echo "verify_binary: binary $b_pass/$b_total hidden $h_pass/$h_total"
echo "VERIFY BINARY $pass/$((pass + fail))"
[ "$fail" -eq 0 ]
