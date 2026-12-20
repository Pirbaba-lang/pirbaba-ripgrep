#!/bin/sh
# verify_context.sh -- Step 6 context-flag verification:
# -A/--after-context, -B/--before-context, -C/--context and the
# separator flags that touch them. Distinct from the rg-diff
# scripts (mainpath_rg_diff.sh, rg_diff.sh): no rg at run time,
# expected stdout is hardcoded (cross-checked against rg 14.1.0
# and docs/step2/parity-context.md), and every case ALSO pins
# expected line counts -- total/match/context/other, where other
# is separators (default "--", custom, or the empty-separator
# blank line) plus any non-classified line (-c/-l output, custom
# field separators). A case fails if exit, bytes, or any count
# disagrees, so a duplicated/dropped context line or a stray
# separator cannot hide inside a near-miss diff.
#
# Pinned semantics: attached/separate/bundled/long values;
# explicit -A/-B partially override -C regardless of order
# (-A0 -C2 == -C2 -A0 == before 2, after 0); repeating one flag
# is last-wins; +1 and 01 are legal values; windows clip at
# BOF/EOF (oversized NUM is legal), touching windows merge with
# no separator, a match inside another window prints once as a
# match line, empty context lines print; "--" also separates
# files (a no-match file contributes nothing), -C0 prints no
# separator anywhere; -m still prints the last match's full
# after-context; -c/--count-matches/-l ignore context; -v swaps
# match/context classification; -o prints context in full;
# -r rewrites match lines only; --passthru vs -A0 is
# order-dependent (last wins, probed); --context-separator /
# --no-context-separator last-wins, empty separator is a blank
# line (not disabled), separator without context is inert;
# invalid/missing/overflowing values are exit 2, empty stdout.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_context.sh
#   sh scripts/verify_context.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# RIPGREP_CONFIG_PATH is unset so a caller's config cannot
# change what is measured. Exit 0 = all passed, 1 = any failed
# or binary missing, 2 = usage error. Last line is always:
#   VERIFY CONTEXT <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_context.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_context: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_context.sh [PRG]" >&2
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
            echo "FAIL verify_context: PRG binary not executable: $PRG" >&2
            echo "VERIFY CONTEXT 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_context: PRG binary not found: $PRG" >&2
            echo "VERIFY CONTEXT 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-context.XXXXXX") || {
    echo "FAIL verify_context: cannot create temp dir" >&2
    echo "VERIFY CONTEXT 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_context: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY CONTEXT 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# a.txt: matches on lines 4 and 9 of 12 (gap of 4 lines between).
printf 'l01\nl02\nl03\nneedle A\nl05\nl06\nl07\nl08\nneedle B\nl10\nl11\nl12\n' >"$tmp/a.txt"
printf 'needle head\nx2\nx3\n' >"$tmp/head.txt"
printf 'y1\ny2\nneedle tail' >"$tmp/tail.txt"
printf 'q1\nq2\n' >"$tmp/none.txt"
printf 't1\nneedle T1\nt3\nt4\nneedle T2\nt6\n' >"$tmp/touch.txt"
printf 'needle M1\nneedle M2\nm3\n' >"$tmp/adj.txt"
printf '\nneedle E\n\n' >"$tmp/empty.txt"
for f in a.txt head.txt tail.txt none.txt touch.txt adj.txt empty.txt; do
    if [ ! -s "$tmp/$f" ]; then
        echo "FAIL verify_context: corpus fixture missing/empty: $f" >&2
        echo "VERIFY CONTEXT 0/1"
        exit 1
    fi
done
cd "$tmp" || {
    echo "FAIL verify_context: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY CONTEXT 0/1"
    exit 1
}

pass=0
fail=0

# counts <file>: echo "total match context other". Match/context
# are the -H -n shapes path:NUM: / path-NUM-; everything else
# (separators, -c/-l lines, custom field separators) is other.
counts() {
    awk '
        /^[A-Za-z0-9_.-]+:[0-9]+:/ { m++; next }
        /^[A-Za-z0-9_.-]+-[0-9]+-/ { c++; next }
        { o++ }
        END { printf "%d %d %d %d", NR, m, c, o }
    ' "$1"
}

# check <name> <want-exit> <total,match,ctx,other> <expected> <args...>
# Expected stdout uses \n escapes; compared byte-exact, counts
# compared independently, stderr must be empty.
check() {
    _name=$1; _want=$2; _counts=$3; _exp=$4; shift 4
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    _got=$(counts "$tmp/out")
    _want_counts=$(printf '%s' "$_counts" | tr ',' ' ')
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] \
        && cmp -s "$tmp/exp" "$tmp/out" && [ "$_got" = "$_want_counts" ]; then
        echo "PASS verify_context/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_context/$_name: exit $_code (want $_want), counts $_got (want $_want_counts)"
        echo "--- expected stdout ---"; cat "$tmp/exp"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

# check_err <name> <args...>: exit 2, empty stdout (counts
# 0,0,0,0), non-empty stderr (wording is free).
check_err() {
    _name=$1; shift
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    _got=$(counts "$tmp/out")
    if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ] \
        && [ "$_got" = "0 0 0 0" ]; then
        echo "PASS verify_context/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_context/$_name: exit $_code (want 2), counts $_got (want 0 0 0 0)"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

# Shared expected blocks for a.txt (matches at 4 and 9).
E_A2='a.txt:4:needle A\na.txt-5-l05\na.txt-6-l06\n--\na.txt:9:needle B\na.txt-10-l10\na.txt-11-l11\n'
E_B2='a.txt-2-l02\na.txt-3-l03\na.txt:4:needle A\n--\na.txt-7-l07\na.txt-8-l08\na.txt:9:needle B\n'
E_B1A2='a.txt-3-l03\na.txt:4:needle A\na.txt-5-l05\na.txt-6-l06\n--\na.txt-8-l08\na.txt:9:needle B\na.txt-10-l10\na.txt-11-l11\n'
E_C1='a.txt-3-l03\na.txt:4:needle A\na.txt-5-l05\n--\na.txt-8-l08\na.txt:9:needle B\na.txt-10-l10\n'
E_MATCHES='a.txt:4:needle A\na.txt:9:needle B\n'

# --- value forms ---------------------------------------------------
check after_attached    0 7,2,4,1 "$E_A2" -H -n -A2 needle a.txt
check before_separate   0 7,2,4,1 "$E_B2" -H -n -B 2 needle a.txt
check asymmetric        0 9,2,6,1 "$E_B1A2" -H -n -B1 -A2 needle a.txt
check long_eq           0 9,2,6,1 "$E_B1A2" -H -n --after-context=2 --before-context=1 needle a.txt
check long_space        0 7,2,4,1 "$E_C1" -H -n --context 1 needle a.txt
check bundled_short     0 2,1,1,0 'head.txt:1:needle head\nhead.txt-2-x2\n' -H -nA1 needle head.txt
check plus_value        0 5,2,2,1 'a.txt:4:needle A\na.txt-5-l05\n--\na.txt:9:needle B\na.txt-10-l10\n' -H -n -A+1 needle a.txt
check leading_zero      0 5,2,2,1 'a.txt-3-l03\na.txt:4:needle A\n--\na.txt-8-l08\na.txt:9:needle B\n' -H -n -B01 needle a.txt

# --- precedence: -A/-B override -C in either order; repeats last-wins
check prec_c_then_a0    0 7,2,4,1 "$E_B2" -H -n -C2 -A0 needle a.txt
check prec_a0_then_c    0 7,2,4,1 "$E_B2" -H -n -A0 -C2 needle a.txt
E_B1A5='a.txt-3-l03\na.txt:4:needle A\na.txt-5-l05\na.txt-6-l06\na.txt-7-l07\na.txt-8-l08\na.txt:9:needle B\na.txt-10-l10\na.txt-11-l11\na.txt-12-l12\n'
check prec_a5_then_c1   0 10,2,8,0 "$E_B1A5" -H -n -A5 -C1 needle a.txt
check prec_c1_then_a5   0 10,2,8,0 "$E_B1A5" -H -n -C1 -A5 needle a.txt
E_B3A1='a.txt-1-l01\na.txt-2-l02\na.txt-3-l03\na.txt:4:needle A\na.txt-5-l05\na.txt-6-l06\na.txt-7-l07\na.txt-8-l08\na.txt:9:needle B\na.txt-10-l10\n'
check prec_b3_then_c1   0 10,2,8,0 "$E_B3A1" -H -n -B3 -C1 needle a.txt
check prec_c1_then_b3   0 10,2,8,0 "$E_B3A1" -H -n -C1 -B3 needle a.txt
check repeat_a_last     0 7,2,4,1 "$E_A2" -H -n -A1 -A2 needle a.txt
check repeat_c_last     0 7,2,4,1 "$E_C1" -H -n -C2 -C1 needle a.txt

# --- window clipping / merging / classification --------------------
check clip_bof_oversize 0 3,1,2,0 'head.txt:1:needle head\nhead.txt-2-x2\nhead.txt-3-x3\n' -H -n -C99 needle head.txt
check clip_eof_no_nl    0 3,1,2,0 'tail.txt-1-y1\ntail.txt-2-y2\ntail.txt:3:needle tail\n' -H -n -C99 needle tail.txt
check whole_file_c99    0 12,2,10,0 'a.txt-1-l01\na.txt-2-l02\na.txt-3-l03\na.txt:4:needle A\na.txt-5-l05\na.txt-6-l06\na.txt-7-l07\na.txt-8-l08\na.txt:9:needle B\na.txt-10-l10\na.txt-11-l11\na.txt-12-l12\n' -H -n -C99 needle a.txt
check touching_merge    0 6,2,4,0 'touch.txt-1-t1\ntouch.txt:2:needle T1\ntouch.txt-3-t3\ntouch.txt-4-t4\ntouch.txt:5:needle T2\ntouch.txt-6-t6\n' -H -n -C1 needle touch.txt
check adjacent_match_wins 0 3,2,1,0 'adj.txt:1:needle M1\nadj.txt:2:needle M2\nadj.txt-3-m3\n' -H -n -C1 needle adj.txt
check empty_context_lines 0 3,1,2,0 'empty.txt-1-\nempty.txt:2:needle E\nempty.txt-3-\n' -H -n -C1 needle empty.txt
check no_match_no_context 1 0,0,0,0 '' -H -n -C2 zzzqqq a.txt

# --- separators between files; -C0 ---------------------------------
check multifile_separator 0 10,3,5,2 'head.txt:1:needle head\nhead.txt-2-x2\n--\na.txt-3-l03\na.txt:4:needle A\na.txt-5-l05\n--\na.txt-8-l08\na.txt:9:needle B\na.txt-10-l10\n' -H -n -C1 needle head.txt none.txt a.txt
check c0_multifile_no_sep 0 3,3,0,0 'head.txt:1:needle head\na.txt:4:needle A\na.txt:9:needle B\n' -H -n -C0 needle head.txt a.txt

# --- mode interactions ---------------------------------------------
check maxcount_after_full 0 3,1,2,0 'a.txt:4:needle A\na.txt-5-l05\na.txt-6-l06\n' -H -n -A2 -m1 needle a.txt
check count_ignores_ctx   0 1,0,0,1 'a.txt:2\n' -H -C2 -c needle a.txt
check count_matches_ignores_ctx 0 1,0,0,1 'a.txt:2\n' -H -C2 --count-matches needle a.txt
check files_with_ignores_ctx 0 1,0,0,1 'a.txt\n' -H -C2 -l needle a.txt
check invert_swaps        0 12,10,2,0 'a.txt:1:l01\na.txt:2:l02\na.txt:3:l03\na.txt-4-needle A\na.txt:5:l05\na.txt:6:l06\na.txt:7:l07\na.txt:8:l08\na.txt-9-needle B\na.txt:10:l10\na.txt:11:l11\na.txt:12:l12\n' -H -n -C1 -v needle a.txt
check only_matching_ctx   0 7,2,4,1 'a.txt-3-l03\na.txt:4:needle\na.txt-5-l05\n--\na.txt-8-l08\na.txt:9:needle\na.txt-10-l10\n' -H -n -C1 -o needle a.txt
check replace_ctx_verbatim 0 2,1,1,0 'head.txt:1:FOUND head\nhead.txt-2-x2\n' -H -n -C1 -r FOUND needle head.txt
E_PASSTHRU='a.txt-1-l01\na.txt-2-l02\na.txt-3-l03\na.txt:4:needle A\na.txt-5-l05\na.txt-6-l06\na.txt-7-l07\na.txt-8-l08\na.txt:9:needle B\na.txt-10-l10\na.txt-11-l11\na.txt-12-l12\n'
check passthru            0 12,2,10,0 "$E_PASSTHRU" -H -n --passthru needle a.txt
check passthru_then_a0    0 2,2,0,0 "$E_MATCHES" -H -n --passthru -A0 needle a.txt
check a0_then_passthru    0 12,2,10,0 "$E_PASSTHRU" -H -n -A0 --passthru needle a.txt

# --- separator flags -------------------------------------------------
E_SEP_CUSTOM='a.txt-3-l03\na.txt:4:needle A\na.txt-5-l05\n===\na.txt-8-l08\na.txt:9:needle B\na.txt-10-l10\n'
E_SEP_NONE='a.txt-3-l03\na.txt:4:needle A\na.txt-5-l05\na.txt-8-l08\na.txt:9:needle B\na.txt-10-l10\n'
check sep_custom          0 7,2,4,1 "$E_SEP_CUSTOM" -H -n --context-separator '===' -C1 needle a.txt
check sep_empty_blank     0 7,2,4,1 'a.txt-3-l03\na.txt:4:needle A\na.txt-5-l05\n\na.txt-8-l08\na.txt:9:needle B\na.txt-10-l10\n' -H -n --context-separator '' -C1 needle a.txt
check sep_disabled        0 6,2,4,0 "$E_SEP_NONE" -H -n --no-context-separator -C1 needle a.txt
check sep_last_custom     0 7,2,4,1 "$E_SEP_CUSTOM" -H -n --no-context-separator --context-separator '===' -C1 needle a.txt
check sep_last_disabled   0 6,2,4,0 "$E_SEP_NONE" -H -n --context-separator '===' --no-context-separator -C1 needle a.txt
check sep_without_context 0 2,2,0,0 "$E_MATCHES" -H -n --context-separator '===' needle a.txt
check field_separators    0 2,0,0,2 'head.txt|1|needle head\nhead.txt~2~x2\n' -H -n --field-match-separator '|' --field-context-separator '~' -C1 needle head.txt

# --- invalid values: exit 2, no stdout ------------------------------
check_err err_negative    -H -n -A -1 needle a.txt
check_err err_alpha       -H -n -A x needle a.txt
check_err err_trailing_junk -H -n -A1x needle a.txt
check_err err_empty_eq    -H -n --after-context= needle a.txt
check_err err_missing_value -H -n -A
check_err err_overflow    -H -n -A 99999999999999999999 needle a.txt

total=$((pass + fail))
echo "VERIFY CONTEXT $pass/$total"
[ "$fail" -eq 0 ]
