#!/bin/sh
# verify_count.sh -- Step 6 count arithmetic: -c/--count,
# --count-matches, --files-without-match, --include-zero.
#
# Distinct from rg_diff/step3 (a few count cases among many),
# verify_exitcodes (which code wins; counts are incidental),
# verify_sort/parallel/multiline/context/binary (count as a
# passenger in their mode): here every case pins the number
# itself, zero suppression, or which files a count mode
# lists, byte-exact with exit code and stderr emptiness.
#
# Pinned contract (src/main.prr search_buf/count_occurrences):
#   -c counts selected LINES per file, --count-matches counts
#   non-overlapping occurrences on selected lines (empty
#   pattern: llen+1 per line; 'aa' in 'aaa aaaa' is 3).
#   Zero counts are suppressed unless --include-zero (which
#   is sticky across later mode switches, a no-op for plain/
#   -l/--files-without-match, and never changes the exit
#   code: all-zero still exits 1). --files-without-match
#   lists files with zero selected lines, empty files
#   included, exit 0 iff it lists something.
#   Output modes are last-flag-wins among -c/-l/-o/
#   --count-matches/--files-without-match (output_mode_clear).
#   A file count always prints "path:count": single file,
#   -I/--no-filename and --null do not change it (--null
#   only NUL-terminates --files-without-match paths).
#   Implicit stdin prints a bare count (zero included even
#   without --include-zero; rg suppresses it); explicit '-'
#   prints "-:count" (rg: bare/suppressed). Duplicates
#   repeat; multi-file output follows the default ascending
#   path order (verify_sort pins ordering itself).
#
# Repo divergences from rg 14.1.0, pinned as-is:
#   single-file/-I/--null -c keeps "path:count" (rg: bare,
#   bare, "path\0count"); -o with -c is last-wins (rg: both
#   orders mean --count-matches); -v --count-matches counts
#   occurrences on inverted lines, i.e. 0, suppressed or
#   shown with --include-zero, exit 0 (rg counts the
#   inverted lines); -m caps occurrences PER LINE in
#   count_occurrences, so --count-matches -m1/-m2 on a.txt
#   is 1/3 (rg: 3/4, -m limits lines only); -m0 still
#   prints zeros under --include-zero and lists every file
#   under --files-without-match, exit 0 (rg: nothing, 1);
#   'a*' on 'aaa aaaa' is 4, empty match after each run
#   included (rg: 2); -q stops at the first selected line,
#   so a matching -c/--count-matches prints nothing, but a
#   no-match --include-zero zero and a --files-without-match
#   listing still print, and
#   -q --files-without-match on a matching file exits 1
#   (rg: silent, 0/1 by listing); implicit-stdin
#   --files-without-match prints nothing and exits 1 even
#   on no-match, explicit '-' prints "-" (rg: <stdin>);
#   --no-include-zero wired Step 8 (rg16 negation).
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_count.sh
#   sh scripts/verify_count.sh [/path/to/pirbaba-ripgrep]
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# RIPGREP_CONFIG_PATH is unset. Exit: 0 all passed, 1 any
# failed/binary missing, 2 usage. Last line is always:
#   VERIFY COUNT <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_count.sh [PRG]"
        exit 0 ;;
esac
if [ "$#" -gt 1 ]; then
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_count.sh [PRG]" >&2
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
            echo "FAIL verify_count: PRG binary not executable: $PRG" >&2
            echo "VERIFY COUNT 0/1"; exit 1
        fi ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_count: PRG binary not found: $PRG" >&2
            echo "VERIFY COUNT 0/1"; exit 1
        fi ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-count.XXXXXX") || {
    echo "FAIL verify_count: cannot create temp dir" >&2
    echo "VERIFY COUNT 0/1"; exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Corpus: a.txt 2 lines/4 occurrences, all.txt every line
# matches (2/3), b.txt never, empty.txt holds nothing,
# sub/c.txt 1/2, sub/d.txt never, o.txt overlap runs,
# w.txt word-boundary traps, many.txt two-digit count,
# nonl.txt no trailing newline, 'sp ace.txt' space in path.
mkdir -p "$tmp/sub" || exit 1
printf 'needle needle needle\nplain\nneedle\n' >"$tmp/a.txt"
printf 'needle\nneedle needle\n' >"$tmp/all.txt"
printf 'plain\nplain2\n' >"$tmp/b.txt"
: >"$tmp/empty.txt"
printf 'x needle needle\n' >"$tmp/sub/c.txt"
printf 'no\n' >"$tmp/sub/d.txt"
printf 'aaa aaaa\n' >"$tmp/o.txt"
printf 'needles needle xneedle needle.\n' >"$tmp/w.txt"
printf 'needle needle' >"$tmp/nonl.txt"
printf 'needle\n' >"$tmp/sp ace.txt"
i=0
while [ "$i" -lt 12 ]; do printf 'needle\n'; i=$((i + 1)); done >"$tmp/many.txt"
cd "$tmp" || exit 1
for f in a.txt all.txt sub/c.txt many.txt; do
    [ -s "$f" ] || { echo "FAIL verify_count: fixture missing: $f" >&2
        echo "VERIFY COUNT 0/1"; exit 1; }
done

pass=0; fail=0
# judge <name> <want-exit> <expected-stdout-\n-escapes> <err:empty|nonempty>
# Reads $tmp/out, $tmp/err and $_code from the caller.
judge() {
    printf '%b' "$3" >"$tmp/exp"
    _why=""
    [ "$_code" -eq "$2" ] || _why="$_why exit=$_code,want=$2"
    cmp -s "$tmp/exp" "$tmp/out" || _why="$_why stdout-differs"
    if [ "$4" = empty ] && [ -s "$tmp/err" ]; then
        _why="$_why stderr-nonempty"
    fi
    if [ "$4" = nonempty ] && [ ! -s "$tmp/err" ]; then
        _why="$_why stderr-empty"
    fi
    if [ -z "$_why" ]; then
        echo "PASS verify_count/$1"; pass=$((pass + 1))
    else
        echo "FAIL verify_count/$1:$_why"
        echo "--- expected stdout ---"; cat "$tmp/exp"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        echo "--- end ---"
        fail=$((fail + 1))
    fi
}
# check <name> <want-exit> <expected> <args...>: stderr empty.
check() {
    _n=$1; _w=$2; _e=$3; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _code=$?
    judge "$_n" "$_w" "$_e" empty
}
# check_err <name> <want-exit> <expected> <args...>: stderr set.
check_err() {
    _n=$1; _w=$2; _e=$3; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _code=$?
    judge "$_n" "$_w" "$_e" nonempty
}
# check_stdin <name> <want-exit> <expected> <input> <args...>
check_stdin() {
    _n=$1; _w=$2; _e=$3; _in=$4; shift 4
    printf '%b' "$_in" | "$PRG" "$@" >"$tmp/out" 2>"$tmp/err"; _code=$?
    judge "$_n" "$_w" "$_e" empty
}

# --- -c: lines, zero suppression, format ---------------------------
check c_single            0 'a.txt:2\n' -c needle a.txt
check c_long_zero_hidden  0 'a.txt:2\n' --count needle a.txt b.txt empty.txt
check c_dir               0 'sub/c.txt:1\n' -c needle sub
check c_dup_repeats       0 'a.txt:2\na.txt:2\n' -c needle a.txt a.txt
check c_two_digit         0 'many.txt:12\n' -c needle many.txt
check c_no_trailing_nl    0 'nonl.txt:1\n' -c needle nonl.txt
check c_space_in_path     0 'sp ace.txt:1\n' -c needle 'sp ace.txt'
check c_nomatch_all       1 '' -c zzz a.txt b.txt
check c_with_filename     0 'a.txt:2\n' -H -c needle a.txt
check c_no_filename_keeps 0 'a.txt:2\n' -I -c needle a.txt
check c_no_filename_long  0 'a.txt:2\n' --no-filename -c needle a.txt b.txt
check c_null_keeps_colon  0 'a.txt:2\n' --null -c needle a.txt b.txt
check c_bundled_invert    0 'a.txt:1\n' -cv needle a.txt
check c_invert            0 'a.txt:1\nb.txt:2\n' -v -c needle a.txt b.txt empty.txt
check c_line_regexp       0 'a.txt:1\nall.txt:1\n' -x -c needle a.txt all.txt
check c_word              0 'w.txt:1\n' -w -c needle w.txt
check c_multi_e           0 'a.txt:3\n' -e needle -e plain -c a.txt
check c_empty_pattern     0 'a.txt:3\nb.txt:2\n' -c '' a.txt b.txt empty.txt
check c_invert_empty_pat  1 '' -v -c '' a.txt

# --- --include-zero -------------------------------------------------
check iz_mixed            0 'a.txt:2\nb.txt:0\nempty.txt:0\n' \
    -c --include-zero needle a.txt b.txt empty.txt
check iz_dir              0 'sub/c.txt:1\nsub/d.txt:0\n' \
    -c --include-zero needle sub
check iz_nomatch_exit1    1 'a.txt:0\nb.txt:0\n' \
    -c --include-zero zzz a.txt b.txt
check iz_before_c_explicit 0 'b.txt:0\na.txt:2\n' \
    --include-zero -c needle b.txt a.txt
check iz_plain_noop       0 'all.txt:needle\nall.txt:needle needle\n' \
    --include-zero needle all.txt
check iz_list_noop        0 'a.txt\n' --include-zero -l needle a.txt b.txt
check iz_survives_switch  0 'a.txt:2\nb.txt:0\n' \
    --include-zero -l -c needle a.txt b.txt

# --- --count-matches: occurrences ----------------------------------
check cm_single           0 'a.txt:4\n' --count-matches needle a.txt
check cm_multi            0 'a.txt:4\nall.txt:3\n' \
    --count-matches needle a.txt all.txt b.txt
check cm_include_zero     0 'a.txt:4\nb.txt:0\nempty.txt:0\n' \
    --count-matches --include-zero needle a.txt b.txt empty.txt
check cm_iz_nomatch_exit1 1 'a.txt:0\nb.txt:0\n' \
    --count-matches --include-zero zzz a.txt b.txt
check cm_overlap          0 'o.txt:3\n' --count-matches aa o.txt
check cm_empty_pattern    0 'a.txt:34\n' --count-matches '' a.txt
check cm_empty_after_run  0 'o.txt:4\n' --count-matches 'a*' o.txt
check cm_caret            0 'a.txt:3\n' --count-matches '^' a.txt
check cm_dollar           0 'a.txt:3\n' --count-matches '$' a.txt
check cm_alternation      0 'a.txt:5\n' --count-matches 'needle|plain' a.txt
check cm_multi_e          0 'a.txt:5\n' -e needle -e plain --count-matches a.txt
check cm_fixed_phrase     0 'a.txt:1\n' -F --count-matches 'needle needle' a.txt
check cm_word             0 'w.txt:2\n' -w --count-matches needle w.txt
check cm_line_regexp      0 'a.txt:1\nall.txt:1\n' \
    -x --count-matches needle a.txt all.txt
check cm_no_trailing_nl   0 'nonl.txt:2\n' --count-matches needle nonl.txt
check cm_null_keeps_colon 0 'a.txt:4\n' --null --count-matches needle a.txt
check cm_no_filename      0 'a.txt:4\n' -I --count-matches needle a.txt b.txt

# --- --files-without-match ------------------------------------------
check fw_mixed            0 'b.txt\nempty.txt\n' \
    --files-without-match needle a.txt b.txt empty.txt all.txt
check fw_dir              0 'sub/d.txt\n' --files-without-match needle sub
check fw_none             1 '' --files-without-match needle a.txt all.txt
check fw_all_nomatch      0 'a.txt\nb.txt\n' \
    --files-without-match zzz a.txt b.txt
check fw_dup_repeats      0 'b.txt\nb.txt\n' \
    --files-without-match needle b.txt b.txt
check fw_empty_only       0 'empty.txt\n' --files-without-match needle empty.txt
check fw_null             0 'b.txt\0' --null --files-without-match needle a.txt b.txt
check fw_include_zero_noop 0 'b.txt\n' \
    --include-zero --files-without-match needle a.txt b.txt
check fw_invert           0 'all.txt\nempty.txt\n' \
    -v --files-without-match needle a.txt b.txt all.txt empty.txt

# --- -m/--max-count interaction --------------------------------------
check c_max1              0 'a.txt:1\n' -c -m 1 needle a.txt
check c_max2              0 'a.txt:2\n' -c --max-count 2 needle a.txt
check cm_max1_per_line    0 'a.txt:1\n' --count-matches -m 1 needle a.txt
check cm_max2_per_line    0 'a.txt:3\n' --count-matches -m 2 needle a.txt
check c_max0              1 '' -c -m 0 needle a.txt
check c_max0_include_zero 1 'a.txt:0\n' -c --include-zero -m 0 needle a.txt
check cm_max0             1 '' --count-matches -m 0 needle a.txt
check cm_max0_include_zero 1 'a.txt:0\n' \
    --count-matches --include-zero -m 0 needle a.txt
check fw_max0_lists_all   0 'a.txt\nb.txt\n' \
    --files-without-match -m 0 needle a.txt b.txt
check fw_max1             0 'b.txt\n' --files-without-match -m 1 needle a.txt b.txt

# --- -v with --count-matches ------------------------------------------
check v_cm_zero_hidden    0 '' -v --count-matches needle a.txt
check v_cm_include_zero   0 'a.txt:0\nb.txt:0\n' \
    -v --count-matches --include-zero needle a.txt b.txt

# --- last output mode wins --------------------------------------------
check mode_c_then_l       0 'a.txt\n' -c -l needle a.txt b.txt
check mode_l_then_c       0 'a.txt:2\n' -l -c needle a.txt b.txt
check mode_cm_then_c      0 'a.txt:2\n' --count-matches -c needle a.txt
check mode_c_then_cm      0 'a.txt:4\n' -c --count-matches needle a.txt
check mode_fw_then_c      0 'a.txt:2\n' --files-without-match -c needle a.txt b.txt
check mode_c_then_fw      0 'b.txt\n' -c --files-without-match needle a.txt b.txt
check mode_o_then_c       0 'a.txt:2\n' -o -c needle a.txt
check mode_c_then_o       0 'a.txt:needle\na.txt:needle\na.txt:needle\na.txt:needle\n' \
    -c -o needle a.txt

# --- -q interaction -----------------------------------------------------
check q_count_silent      0 '' -q -c needle a.txt
check q_cm_silent         0 '' -q --count-matches needle a.txt
check q_fw_match_exit1    1 '' -q --files-without-match needle a.txt
check q_fw_nomatch_lists  0 'b.txt\n' -q --files-without-match needle b.txt
check q_c_iz_nomatch      1 'a.txt:0\n' -q -c --include-zero zzz a.txt

# --- stdin ---------------------------------------------------------------
check_stdin stdin_c_bare        0 '2\n' 'needle needle\nx needle\n' -c needle
check_stdin stdin_c_zero_bare   1 '0\n' 'x\n' -c zzz
check_stdin stdin_cm_dash       0 '-:3\n' 'needle needle\nneedle\n' \
    --count-matches needle -
check_stdin stdin_c_dash_zero   1 '-:0\n' 'x\n' -c zzz -
check_stdin stdin_fw_implicit   1 '' 'x\n' --files-without-match needle
check_stdin stdin_fw_dash       0 '-\n' 'x\n' --files-without-match needle -
check_stdin stdin_fw_dash_match 1 '' 'needle\n' --files-without-match needle -

# --- errors / partial results ---------------------------------------------
check no_include_zero_wired 0 'a.txt:2\n' --no-include-zero -c needle a.txt
check_err err_count_equals    2 '' --count=1 needle a.txt
check_err cm_partial_missing  2 'a.txt:4\n' --count-matches needle a.txt nope.txt
check_err fw_partial_missing  2 'b.txt\n' \
    --files-without-match needle b.txt nope.txt
check_err c_bad_regex         2 '' -c '(' a.txt

total=$((pass + fail))
echo "VERIFY COUNT $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
