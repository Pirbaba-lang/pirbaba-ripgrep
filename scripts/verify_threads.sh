#!/bin/sh
# verify_threads.sh -- Step 6 -j/--threads value + dispatch,
# Step 10 default auto-parallel.
#
# Distinct from verify_parallel.sh, which pins byte-identity
# of -jN vs -j1 across output modes on a 37-file corpus:
# nothing here compares two thread counts against each
# other. Every expected stdout below is hardcoded, and the
# cases target what parallel does not: the exact value
# grammar and its boundaries, bundled/placement forms,
# config-file threads, and the gates that keep a search
# OFF the parallel path entirely.
#
# Pinned contract (src/main.prr):
#   Step 10: default is AUTO (slot 312 init 0, the auto
#   sentinel); no flag, explicit -j0/--threads=0 and config
#   threads=0 are the same auto, -j1/config threads=1 is
#   single, argv overrides config. cpu_count() =
#   sched_getaffinity popcount, clamped to 64, fallback 4,
#   minimum 1. Values are
#   parse_num (digits only, <=100000000) then capped at 256
#   in apply_value kind 106: 256 is legal, 257 is exit 2,
#   leading zeros are fine (0002, 00 = auto), while +2, -1,
#   2.0, 2x, " 2", empty and huge values are all exit 2
#   with empty stdout. rg has no 256 cap; the cap is ours.
#   Forms: -jN, -j N, -j=N, --threads N, --threads=N, and
#   -j bundled after bools (-nj2, -ij2); -jn2/-j2n are
#   errors because everything after j is the value. The
#   value token is consumed unconditionally (-j needle is
#   an invalid value, not a pattern; -j -- likewise), the
#   last -j wins, but an invalid value anywhere in the
#   sequence errors even if a later -j is valid. Flags
#   after the pattern are paths: `needle -j2 tree` searches
#   tree, reports -j2 missing, exits 2. With -e/-f the flag
#   may follow the pattern source. `--` ends flag parsing.
#   Dispatch (run_search): the Step 10 heuristic applies
#   ONLY to auto (slot was 0): collected count < 8 stays
#   sequential; otherwise effective workers =
#   min(cpu_count(), count / 4) with integer division, and
#   effective < 2 stays sequential. Explicit N > 1 keeps
#   the old dispatch with no heuristic: parallel runs when
#   nthreads > 1 AND collected paths > 1 AND not -q.
#   --files returns before the parallel branch, stdin is
#   searched inline during collection (so its output
#   precedes the sorted files even under -j4), and a
#   single path / empty dir / -q never spawn workers --
#   which is what makes -j256 testable here without
#   spawning 256 threads. Hardcoded stdout cannot observe
#   the worker count, so the default/-j0/-j1 cases below
#   pin the same exact output on small (5, sequential
#   branch) and many (12, auto branch) trees; the heuristic
#   arithmetic itself lives in run_search. Chunking is contiguous
#   ceil(count/nthreads) per worker, so -j4/-j6/-j9 over
#   5 files exercise ragged and empty trailing chunks.
#   Worker capture buffers start at 64 KiB and double
#   (out_write slot 616); the big corpus puts >128 KiB
#   through one worker to cross two reallocations.
#   Config: RIPGREP_CONFIG_PATH lines are tokens applied
#   before argv (a value may sit on the next line), argv
#   -j overrides config (config threads=1 is single,
#   config threads=0 is auto), an invalid config value errors
#   before argv is read, and --no-config anywhere in argv
#   skips the config entirely.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_threads.sh
#   sh scripts/verify_threads.sh [/path/to/pirbaba-ripgrep]
# PRG defaults to ./pirbaba-ripgrep (caller's cwd); a bare
# name uses PATH. RIPGREP_CONFIG_PATH is unset except in
# the config cases, which set it explicitly.
# Exit: 0 all passed, 1 any failed/binary missing, 2 usage.
# Last line is always:  VERIFY THREADS <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_threads.sh [PRG]"
        exit 0 ;;
esac
if [ "$#" -gt 1 ]; then
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_threads.sh [PRG]" >&2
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
    */*)
        if [ ! -f "$PRG" ] || [ ! -x "$PRG" ]; then
            echo "FAIL verify_threads: PRG binary not executable: $PRG" >&2
            echo "VERIFY THREADS 0/1"; exit 1
        fi ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_threads: PRG binary not found: $PRG" >&2
            echo "VERIFY THREADS 0/1"; exit 1
        fi ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-threads.XXXXXX") || {
    echo "FAIL verify_threads: cannot create temp dir" >&2
    echo "VERIFY THREADS 0/1"; exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Corpus: 5 small files (2 needle lines each, filler between
# so -n shows lines 1 and 3), one single file, one dash-
# pattern file, an empty dir, a pattern file, 4 big
# files of 3000 needle lines (per-file output >64 KiB), and
# 12 many/ files (Step 10: over the auto count < 8 threshold,
# so default/-j0 take the auto branch there; tree's 5 stay
# on the sequential branch).
mkdir -p "$tmp/tree" "$tmp/big" "$tmp/empty" "$tmp/many" || exit 1
for f in a b c d e; do
    printf 'needle %s1\nfiller %s\nneedle %s2\n' "$f" "$f" "$f" \
        >"$tmp/tree/$f.txt"
done
i=1
while [ "$i" -le 12 ]; do
    printf 'needle m%02d\nfiller\n' "$i" \
        >"$tmp/many/f$(printf '%02d' "$i").txt"
    i=$((i + 1))
done
printf 'needle single\n' >"$tmp/single.txt"
printf -- '-needle dash\n' >"$tmp/dash.txt"
printf 'needle\n' >"$tmp/pat.txt"
for n in 1 2 3 4; do
    awk -v f="$n" 'BEGIN { for (i = 1; i <= 3000; i++)
        printf "needle b%d line%d\n", f, i }' >"$tmp/big/b$n.txt"
done
cd "$tmp" || exit 1
[ "$(wc -l <big/b1.txt)" -eq 3000 ] && [ -s tree/e.txt ] \
    && [ -s many/f12.txt ] || {
    echo "FAIL verify_threads: fixture wrong" >&2
    echo "VERIFY THREADS 0/1"; exit 1; }

pass=0; fail=0
report_fail() { # <name> <want-exit> <got-exit>
    echo "FAIL verify_threads/$1: exit $3, expected $2"
    echo "--- expected stdout ---"; head -c 2048 "$tmp/exp"
    echo "--- actual stdout ---"; head -c 2048 "$tmp/out"
    echo "--- actual stderr ---"; head -c 2048 "$tmp/err"
    echo "--- end ---"
    fail=$((fail + 1))
}
# check <name> <want-exit> <expected-\n-escapes> <args...>
# Byte-exact stdout, in order; stderr must be empty.
check() {
    _n=$1; _w=$2; printf '%b' "$3" >"$tmp/exp"; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    if [ "$_c" -eq "$_w" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_threads/$_n"; pass=$((pass + 1))
    else report_fail "$_n" "$_w" "$_c"; fi
}
# check_err <name> <args...>: exit 2, empty stdout, stderr set.
check_err() {
    _n=$1; shift; : >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    if [ "$_c" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        echo "PASS verify_threads/$_n"; pass=$((pass + 1))
    else report_fail "$_n" 2 "$_c"; fi
}
# check_partial <name> <expected> <args...>: exit 2 and stderr
# set, but stdout still carries the exact partial result.
check_partial() {
    _n=$1; printf '%b' "$2" >"$tmp/exp"; shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    if [ "$_c" -eq 2 ] && [ -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_threads/$_n"; pass=$((pass + 1))
    else report_fail "$_n" 2 "$_c"; fi
}
# check_stdin <name> <want> <expected> <input> <args...>
check_stdin() {
    _n=$1; _w=$2; printf '%b' "$3" >"$tmp/exp"; printf '%b' "$4" >"$tmp/in"
    shift 4
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" <"$tmp/in"; _c=$?
    if [ "$_c" -eq "$_w" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_threads/$_n"; pass=$((pass + 1))
    else report_fail "$_n" "$_w" "$_c"; fi
}
# check_cfg <name> <want> <expected> <config-\n-escapes> <args...>
check_cfg() {
    _n=$1; _w=$2; printf '%b' "$3" >"$tmp/exp"; printf '%b' "$4" >"$tmp/cfg"
    shift 4
    RIPGREP_CONFIG_PATH="$tmp/cfg" "$PRG" "$@" \
        >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    if [ "$_c" -eq "$_w" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_threads/$_n"; pass=$((pass + 1))
    else report_fail "$_n" "$_w" "$_c"; fi
}
# check_cfg_err <name> <config-\n-escapes> <args...>
check_cfg_err() {
    _n=$1; printf '%b' "$2" >"$tmp/cfg"; shift 2; : >"$tmp/exp"
    RIPGREP_CONFIG_PATH="$tmp/cfg" "$PRG" "$@" \
        >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    if [ "$_c" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        echo "PASS verify_threads/$_n"; pass=$((pass + 1))
    else report_fail "$_n" 2 "$_c"; fi
}

PLAIN='tree/a.txt:needle a1\ntree/a.txt:needle a2\ntree/b.txt:needle b1\ntree/b.txt:needle b2\ntree/c.txt:needle c1\ntree/c.txt:needle c2\ntree/d.txt:needle d1\ntree/d.txt:needle d2\ntree/e.txt:needle e1\ntree/e.txt:needle e2\n'
NUMBERED='tree/a.txt:1:needle a1\ntree/a.txt:3:needle a2\ntree/b.txt:1:needle b1\ntree/b.txt:3:needle b2\ntree/c.txt:1:needle c1\ntree/c.txt:3:needle c2\ntree/d.txt:1:needle d1\ntree/d.txt:3:needle d2\ntree/e.txt:1:needle e1\ntree/e.txt:3:needle e2\n'
LIST='tree/a.txt\ntree/b.txt\ntree/c.txt\ntree/d.txt\ntree/e.txt\n'
SINGLE='single.txt:needle single\n'
MANY='many/f01.txt:needle m01\nmany/f02.txt:needle m02\nmany/f03.txt:needle m03\nmany/f04.txt:needle m04\nmany/f05.txt:needle m05\nmany/f06.txt:needle m06\nmany/f07.txt:needle m07\nmany/f08.txt:needle m08\nmany/f09.txt:needle m09\nmany/f10.txt:needle m10\nmany/f11.txt:needle m11\nmany/f12.txt:needle m12\n'

# --- Step 10 default auto -------------------------------------
# many/ has 12 paths (>= 8: auto branch, effective workers =
# min(cpu, 12 / 4)); tree has 5 (< 8: sequential branch).
# Default, explicit -j0 and explicit -j1 must all produce the
# same hardcoded output in both branches.
check default_auto_many 0 "$MANY" needle many
check auto_j0_many 0 "$MANY" -j0 needle many
check auto_long0_many 0 "$MANY" --threads=0 needle many
check single_j1_many 0 "$MANY" -j1 needle many
check default_auto_small 0 "$PLAIN" needle tree
check auto_j0_small 0 "$PLAIN" -j0 needle tree
check single_j1_small 0 "$PLAIN" -j1 needle tree
# Default never spawns for --files / -q / single path either.
check default_files 0 "$LIST" --files tree
check default_quiet_hit 0 '' -q needle many
check default_quiet_miss 1 '' -q zzz_no_such_needle many
check default_single 0 "$SINGLE" needle single.txt

# --- chunk shapes over 5 files (ragged + empty chunks) ------
check chunk_j2 0 "$PLAIN" -j2 needle tree
check chunk_j3 0 "$PLAIN" -j3 needle tree
check chunk_j4_ragged 0 "$PLAIN" -j4 needle tree
check chunk_j5_exact 0 "$PLAIN" -j5 needle tree
check chunk_j6_empty_worker 0 "$PLAIN" -j6 needle tree
check chunk_j9_empty_workers 0 "$PLAIN" -j9 needle tree
check dup_file_x3_j2 0 \
    'tree/a.txt:needle a1\ntree/a.txt:needle a2\ntree/a.txt:needle a1\ntree/a.txt:needle a2\ntree/a.txt:needle a1\ntree/a.txt:needle a2\n' \
    -j2 needle tree/a.txt tree/a.txt tree/a.txt

# --- value forms and boundaries ------------------------------
check form_short_eq 0 "$PLAIN" -j=2 needle tree
check form_leading_zero_one 0 "$PLAIN" -j01 needle tree
check form_leading_zeros 0 "$PLAIN" -j0002 needle tree
check form_long_leading_zeros 0 "$PLAIN" --threads=0002 needle tree
check form_auto_00 0 "$PLAIN" -j00 needle tree
check form_auto_long_00 0 "$PLAIN" --threads=00 needle tree
# 255/256 accepted at the cap; single path keeps them off
# the parallel path, so no worker spawn is needed to prove it.
check cap_255_single 0 "$SINGLE" -j255 needle single.txt
check cap_256_single 0 "$SINGLE" -j256 needle single.txt
check cap_256_long_single 0 "$SINGLE" --threads=256 needle single.txt
check cap_256_leading_zeros 0 "$SINGLE" -j000256 needle single.txt
check bundled_nj2 0 "$NUMBERED" -nj2 needle tree
check bundled_ij2 0 "$PLAIN" -ij2 NEEDLE tree
check bundled_nj_eq 0 "$NUMBERED" -nj=2 needle tree

# --- last-wins (valid sequences) ------------------------------
check last_auto_then_one 0 "$PLAIN" -j0 -j1 needle tree
check last_one_then_auto 0 "$PLAIN" -j1 -j0 needle tree
check last_long_then_short 0 "$PLAIN" --threads=8 -j1 needle tree
check last_short_then_long 0 "$PLAIN" -j8 --threads=1 needle tree
check last_same_twice 0 "$PLAIN" -j2 -j2 needle tree

# --- placement: -e/-f, --, after-pattern ----------------------
check after_regexp_flag 0 "$PLAIN" -e needle -j2 tree
check before_regexp_flag 0 "$PLAIN" -j2 -e needle tree
check after_file_flag 0 "$PLAIN" -f pat.txt -j2 tree
check dashdash_pattern 0 "$PLAIN" -j2 -- needle tree
check dashdash_dash_pattern 0 'dash.txt:-needle dash\n' \
    --threads=2 -- -needle dash.txt
check_partial after_pattern_is_path "$PLAIN" needle -j2 tree
check_partial after_pattern_long_is_path "$PLAIN" needle tree --threads

# --- dispatch gates: never parallel ---------------------------
check files_j8 0 "$LIST" -j8 --files tree
check files_j256 0 "$LIST" --threads=256 --files tree
check files_j0 0 "$LIST" -j0 --files tree
check empty_dir_j8 1 '' -j8 needle empty
check quiet_j8_hit 0 '' -j8 -q needle tree
check quiet_j8_miss 1 '' -j8 -q zzz_no_such_needle tree
check quiet_j256_hit 0 '' -j256 -q needle tree
check_stdin stdin_only_j8 0 '-:needle s1\n-:needle s2\n' \
    'needle s1\nfiller\nneedle s2\n' -j8 needle -
check_stdin stdin_before_files_j4 0 \
    '-:needle stdin\ntree/b.txt:needle b1\ntree/b.txt:needle b2\ntree/a.txt:needle a1\ntree/a.txt:needle a2\n' \
    'needle stdin\n' -j4 needle tree/b.txt - tree/a.txt

# --- worker capture growth (>64 KiB, >128 KiB per worker) -----
check big_count_j2 0 \
    'big/b1.txt:3000\nbig/b2.txt:3000\nbig/b3.txt:3000\nbig/b4.txt:3000\n' \
    -j2 -c needle big
# -j2 over 4 files: 2 files/worker, ~150 KiB captured each.
"$PRG" -j2 needle big >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
_lines=$(wc -l <"$tmp/out" | tr -d '[:space:]')
_head=$(head -n 1 "$tmp/out"); _tail=$(tail -n 1 "$tmp/out")
_mid=$(sed -n '6001p' "$tmp/out")
printf '%b' 'big/b1.txt:needle b1 line1\n' >"$tmp/exp"
if [ "$_c" -eq 0 ] && [ ! -s "$tmp/err" ] && [ "$_lines" -eq 12000 ] \
    && [ "$_head" = 'big/b1.txt:needle b1 line1' ] \
    && [ "$_mid" = 'big/b3.txt:needle b3 line1' ] \
    && [ "$_tail" = 'big/b4.txt:needle b4 line3000' ]; then
    echo "PASS verify_threads/big_capture_j2"; pass=$((pass + 1))
else report_fail big_capture_j2 0 "$_c"; fi

# --- config-file threads ---------------------------------------
check_cfg cfg_long_eq 0 "$PLAIN" '--threads=4\n' needle tree
check_cfg cfg_value_next_line 0 "$PLAIN" '--threads\n4\n' needle tree
check_cfg cfg_short 0 "$PLAIN" '-j4\n' needle tree
check_cfg cfg_auto 0 "$PLAIN" '-j0\n' needle tree
check_cfg cfg_long_zero_auto 0 "$MANY" '--threads=0\n' needle many
check_cfg cfg_one_single 0 "$MANY" '--threads=1\n' needle many
check_cfg cfg_short_one_single 0 "$PLAIN" '-j1\n' needle tree
check_cfg cfg_argv_overrides 0 "$PLAIN" '-j4\n' -j1 needle tree
check_cfg cfg_one_argv_auto_overrides 0 "$MANY" '-j1\n' \
    -j0 needle many
check_cfg cfg_auto_argv_one_overrides 0 "$MANY" '-j0\n' \
    -j1 needle many
check_cfg cfg_comment_skipped 0 "$PLAIN" \
    '#--threads=999\n--threads=2\n' needle tree
check_cfg cfg_no_config_skips_bad 0 "$PLAIN" '-j999\n' \
    --no-config needle tree
check_cfg_err cfg_invalid_before_argv '-j999\n' -j2 needle tree
check_cfg_err cfg_missing_value '--threads\n' needle tree
check_cfg_err cfg_over_cap '--threads=257\n' needle tree

# --- invalid values: exit 2, empty stdout ----------------------
check_err err_over_cap_zeros -j000257 needle tree
check_err err_cap_plus_one_long --threads=257 needle single.txt
check_err err_huge_at_parse_cap -j100000000 needle tree
check_err err_huge_over_parse_cap -j100000001 needle tree
check_err err_huge_many_digits --threads=999999999999 needle tree
check plus_ok 0 "$PLAIN" -j+2 needle tree
check plus_long_ok 0 "$PLAIN" --threads=+2 needle tree
check_err err_negative_zero -j-0 needle tree
check_err err_negative_long --threads=-1 needle tree
check_err err_decimal -j2.0 needle tree
check_err err_suffix_junk -j2x needle tree
check_err err_prefix_junk --threads=x2 needle tree
check_err err_leading_space -j' 2' needle tree
check_err err_trailing_space --threads='2 ' needle tree
check_err err_empty_long_eq --threads= needle tree
check_err err_empty_short_eq -j= needle tree
check_err err_double_eq_short -j==2 needle tree
check_err err_double_eq_long --threads==2 needle tree
check_err err_bundled_jn -jn2 needle tree
check_err err_bundled_j2n -j2n needle tree
check_err err_capital_j -J2 needle tree
check_err err_prefix_long --thread=2 needle tree
check_err err_suffixed_long --threads2=2 needle tree
check_err err_upper_long --THREADS=2 needle tree
check_err err_value_is_pattern -j needle tree
check_err err_value_is_dashdash -j -- needle tree
check_err err_value_is_flag -j -2 needle tree
check_err err_value_is_threads_flag --threads -j2 needle tree
check_err err_invalid_then_valid -j999 -j2 needle tree
check_err err_valid_then_invalid -j2 -j999 needle tree
check_err err_invalid_long_then_valid --threads=257 --threads=2 needle tree

total=$((pass + fail))
echo "VERIFY THREADS $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
