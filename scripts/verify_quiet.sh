#!/bin/sh
# verify_quiet.sh -- Step 6 -q/--quiet verification: silence
# itself, only. Distinct from verify_exitcodes.sh (which code
# wins), verify_count.sh (-q -c/--count-matches/files-without),
# verify_stats.sh (--stats/--json summary numbers), and the
# -q spot checks in invert/only/max/fixed/smartcase/parallel/
# stdin scripts: here every case pins that quiet suppresses
# the output a mode would otherwise print, in every spelling
# and search path, while the exit code still reports match.
#
# Contract (rg 14.1.0): -q/--quiet prints nothing on stdout
# for plain/context/heading/vimgrep/replace/color/-l/--files/
# -U modes and stops at the first selected line/file; --json
# keeps only its summary event; errors still go to stderr
# with exit 2 (unless --no-messages). There is no --no-quiet
# or --silent alias and --quiet takes no =value.
#
# Known main.prr gaps this pins (quiet checked only in the
# plain line loop, G624): -U, --json events, --files and the
# >=16MiB streaming path do not consult G624, so those cases
# FAIL until main honours quiet there. Do not weaken them to
# match the bug.
#
# Usage: PRG=./pirbaba-ripgrep sh scripts/verify_quiet.sh [PRG]
# PRG defaults to ./pirbaba-ripgrep (caller's cwd); a bare
# name uses PATH. RIPGREP_CONFIG_PATH is unset. Exit 0 iff
# all pass; last line: VERIFY QUIET <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help) echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_quiet.sh [PRG]"; exit 0 ;;
esac
[ "$#" -gt 1 ] && { echo "verify_quiet: too many arguments" >&2; exit 2; }
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;
    */*) PRG="$(pwd)/$PRG" ;;
    *) ;;
esac
case "$PRG" in
    */*) [ -f "$PRG" ] && [ -x "$PRG" ] || { echo "FAIL verify_quiet: PRG not executable: $PRG" >&2; echo "VERIFY QUIET 0/1"; exit 1; } ;;
    *) command -v "$PRG" >/dev/null 2>&1 || { echo "FAIL verify_quiet: PRG not found: $PRG" >&2; echo "VERIFY QUIET 0/1"; exit 1; } ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-quiet.XXXXXX") || { echo "VERIFY QUIET 0/1"; exit 1; }
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || exit 1

mkdir -p sub emptydir
printf 'alpha needle\nbeta\ngamma needle needle\n' >a.txt
printf 'beta\ndelta\n' >b.txt
printf 'needle\n' >sub/c.txt
printf 'tail needle' >nonl.txt
: >empty.txt
printf 'nee\0dle needle\n' >bin.dat

pass=0 fail=0
# check NAME CODE ERR(empty|any) ARGS... -- stdout must be empty
check() {
    _name=$1 _code=$2 _err=$3; shift 3
    "$PRG" "$@" >out 2>err </dev/null; _c=$?
    _ok=1
    [ "$_c" -eq "$_code" ] || _ok=0
    [ -s out ] && _ok=0
    case "$_err" in
        empty) [ -s err ] && _ok=0 ;;
        any) [ -s err ] || _ok=0 ;;
    esac
    if [ "$_ok" -eq 1 ]; then
        pass=$((pass + 1)); printf 'ok %d - %s\n' $((pass + fail)) "$_name"
    else
        fail=$((fail + 1))
        printf 'not ok %d - %s (exit %s, want %s; stdout %s bytes, stderr %s bytes)\n' \
            $((pass + fail)) "$_name" "$_c" "$_code" "$(wc -c <out | tr -d ' ')" "$(wc -c <err | tr -d ' ')" >&2
        head -c 512 out >&2; head -c 512 err >&2
    fi
}
# check_stdin NAME CODE INPUT ARGS... -- stdout/stderr empty
check_stdin() {
    _name=$1 _code=$2 _in=$3; shift 3
    printf '%s' "$_in" | "$PRG" "$@" >out 2>err; _c=$?
    if [ "$_c" -eq "$_code" ] && [ ! -s out ] && [ ! -s err ]; then
        pass=$((pass + 1)); printf 'ok %d - %s\n' $((pass + fail)) "$_name"
    else
        fail=$((fail + 1)); printf 'not ok %d - %s (exit %s, want %s)\n' $((pass + fail)) "$_name" "$_c" "$_code" >&2
    fi
}

# --- spellings and placement -------------------------------------------
check long_match        0 empty --quiet needle a.txt
check long_nomatch      1 empty --quiet zzz a.txt
check cluster_nq        0 empty -nq needle a.txt
check cluster_qn        0 empty -qn needle a.txt
check repeated          0 empty -q -q --quiet needle a.txt
check after_regexp      0 empty -e needle -q a.txt
check dashdash          0 empty -q -- needle a.txt
check dashdash_dashpat  1 empty -q -- -needle a.txt
check eq_value_err      2 any   --quiet=true needle a.txt
check no_quiet_err      2 any   --no-quiet needle a.txt
check silent_alias_err  2 any   --silent needle a.txt

# --- suppression breadth (plain path) ----------------------------------
check context           0 empty -q -C 2 needle a.txt
check heading           0 empty -q --heading needle a.txt
check vimgrep           0 empty -q --vimgrep needle a.txt
check replace           0 empty -q -r X needle a.txt
check color_always      0 empty -q --color always needle a.txt
check files_with        0 empty -q -l needle a.txt b.txt sub/c.txt
check files_with_none   1 empty -q -l zzz a.txt b.txt
check binary_notice     0 empty -q needle bin.dat
check dir_match         0 empty -q needle sub
check dir_nomatch       1 empty -q zzz sub
check empty_pattern     0 empty -q '' a.txt
check empty_file        1 empty -q needle empty.txt
check last_line_nonl    0 empty -q needle nonl.txt
check_stdin stdin_dash_match   0 'beta
needle
' -q needle -
check_stdin stdin_dash_nomatch 1 'beta
' -q needle -

# --- modes that must not leak (known G624 gaps, see header) ------------
check multiline         0 empty -q -U needle a.txt
check multiline_span    0 empty -q -U --multiline-dotall 'alpha.*gamma' a.txt
check files_list        0 empty -q --files sub
check files_empty       1 empty -q --files emptydir

# --json: only the summary event survives, match or not.
for _spec in 'json_match 0 needle' 'json_nomatch 1 zzz'; do
    set -- $_spec
    "$PRG" -q --json "$3" a.txt >out 2>err </dev/null; _c=$?
    if [ "$_c" -eq "$2" ] && [ ! -s err ] \
        && [ "$(wc -l <out | tr -d ' ')" -eq 1 ] \
        && grep -qF '"type":"summary"' out \
        && ! grep -qF '"type":"match"' out \
        && ! grep -qF '"type":"begin"' out; then
        pass=$((pass + 1)); printf 'ok %d - %s\n' $((pass + fail)) "$1"
    else
        fail=$((fail + 1)); printf 'not ok %d - %s (exit %s, want %s; %s stdout lines)\n' \
            $((pass + fail)) "$1" "$_c" "$2" "$(wc -l <out | tr -d ' ')" >&2
    fi
done

# --- errors are not quieted --------------------------------------------
check bad_regex         2 any   -q '[' a.txt
check no_messages_miss  2 empty -q --no-messages needle nope.txt
check no_messages_hit   0 empty --no-messages -q needle a.txt

# --- early exit is observable ------------------------------------------
# a.txt sorts before zfifo; opening the FIFO would block, so
# returning at all (under timeout) proves -q stopped at the
# first matching file instead of scanning on silently.
if command -v mkfifo >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1; then
    mkfifo zfifo
    timeout 5 "$PRG" -q needle a.txt zfifo >out 2>err </dev/null; _c=$?
    if [ "$_c" -eq 0 ] && [ ! -s out ] && [ ! -s err ]; then
        pass=$((pass + 1)); printf 'ok %d - %s\n' $((pass + fail)) early_exit_fifo
    else
        fail=$((fail + 1)); printf 'not ok %d - early_exit_fifo (exit %s, want 0; 124 = blocked on FIFO)\n' $((pass + fail)) "$_c" >&2
    fi
    rm -f zfifo
else
    echo "skip early_exit_fifo (mkfifo/timeout unavailable)"
fi

# >=16MiB routes to the streaming path, which must honour -q
# too. Sparse tail keeps this cheap; needle is on line 1.
printf 'needle\n' >big.txt
if truncate -s 16777217 big.txt 2>/dev/null; then
    check stream_big_match 0 empty -q needle big.txt
    check stream_big_list  0 empty -q -l needle big.txt
else
    echo "skip stream_big (truncate unavailable)"
fi

echo "VERIFY QUIET $pass/$((pass + fail))"
[ "$fail" -eq 0 ]
