#!/bin/sh
# wired_cases.sh -- Step 5 wired-behaviour cases for pirbaba-ripgrep.
#
# Pins the behaviours that are actually wired into the binary (as
# opposed to the model-only st4_* modules): streaming-shaped input
# (stdin / '-' / no trailing newline / many-line and long-line
# files), the Unicode subset (UTF-8 literals, Latin-1 folding,
# \p{L}/\p{N} subset ranges -- NOT full Unicode tables, R19),
# case handling (-i/-S/-s precedence, (?i), -F -i), honest PCRE2
# refusal (lookaround/backreferences under -P exit 2, never a
# silent subset approximation, R17), file types (-t/-T/--type-add/
# --type-list), and flag surface basics (unknown flag, missing
# argument, '--' separator, bundled shorts, --iglob).
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/wired_cases.sh
#   sh scripts/wired_cases.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (relative to the caller's
# working directory; resolved before this script cd's into its
# temp corpus). A bare name is left for PATH lookup. An optional
# positional argument overrides PRG.
#
# There is no skip-if-absent path: a missing behaviour FAILs and
# the script exits 1. Exit status: 0 if every case passed, 1 if
# any case failed or the binary is missing/not executable, 2 on
# usage error.
#
# Except for -h/--help and usage errors, the last line of output
# is always:
#   WIRED CASES <passed>/<total>
#
# Output contract assumed (Steps 1-4): file matches print
# "path:text" ("path:lineno:text" with -n), stdin prints bare
# text, -l prints paths, -c prints "path:count" for files and a
# bare count for stdin. Exit codes: 0 match, 1 no match, 2 error
# (empty stdout, message on stderr). Match/no-match runs must
# leave stderr empty: a warning there is a divergence, not noise
# to wave through.
#
# RIPGREP_CONFIG_PATH is unset below: the binary reads it (config
# tokens are prepended to argv), so a caller's config file must
# not be able to change what these cases measure.

set -u

unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/wired_cases.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "wired_cases: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/wired_cases.sh [PRG]" >&2
    exit 2
fi
if [ "$#" -eq 1 ]; then
    PRG=$1
fi

# Resolve PRG before cd-ing into the temp corpus, while a relative
# path still means what the caller meant.
if [ -z "${PRG:-}" ]; then
    PRG=./pirbaba-ripgrep
fi
case "$PRG" in
    /*) ;;                       # absolute: keep as is
    */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
    *) ;;                        # bare name: PATH lookup
esac

case "$PRG" in
    */*)
        # -f as well as -x: a directory is "executable" too.
        if [ ! -f "$PRG" ] || [ ! -x "$PRG" ]; then
            echo "FAIL wired_cases: PRG binary not executable: $PRG" >&2
            echo "WIRED CASES 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL wired_cases: PRG binary not found: $PRG" >&2
            echo "WIRED CASES 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-wired.XXXXXX") || {
    echo "FAIL wired_cases: cannot create temp dir" >&2
    echo "WIRED CASES 0/1"
    exit 1
}
# Anchor tmp at an absolute path: a relative TMPDIR would make
# "$tmp/exp" etc. point inside the corpus after the cd below,
# and the EXIT trap would rm a path relative to the wrong cwd
# (leaking the real temp dir).
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL wired_cases: cannot resolve temp dir: $tmp" >&2
    echo "WIRED CASES 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

pass=0
fail=0

# --- corpus -----------------------------------------------------------
printf 'alpha needle beta\nneedle hay\nplain\n' >"$tmp/a.txt"
printf 'Needle one\nNEEDLE two\nneedle three\nplain\n' >"$tmp/case.txt"
printf 'Hello there\nhello there\nHELLO there\n' >"$tmp/smart.txt"
printf 'caf\303\251 needle\nCAF\303\211 needle\n' >"$tmp/latin1.txt"
printf '\340\246\254\340\246\276\340\246\202\340\246\262\340\246\276 needle \340\246\254\340\246\276\340\246\202\340\246\262\340\246\276\nplain\n' \
    >"$tmp/bangla.txt"
printf 'abc 123 def\n' >"$tmp/classes.txt"
printf 'bad \303( needle here\n' >"$tmp/invalid.txt"
printf -- '-needle dash\nplain\n' >"$tmp/dash.txt"
printf 'first needle' >"$tmp/nonl.txt"
: >"$tmp/empty.txt"

mkdir -p "$tmp/tree/sub" "$tmp/glob"
printf 'needle rs\n' >"$tmp/tree/x.rs"
printf 'needle rs sub\n' >"$tmp/tree/sub/z.rs"
printf 'needle py\n' >"$tmp/tree/y.py"
printf 'needle html\n' >"$tmp/tree/page.html"
printf 'needle upper\n' >"$tmp/glob/UP.TXT"
printf 'needle lower\n' >"$tmp/glob/low.txt"

# Many-line file: 5000 filler lines (7 bytes each), needle on the
# last line. Byte offset of line 5001 is therefore 35000.
awk 'BEGIN { for (i = 0; i < 5000; i++) print "filler"; print "needle end" }' \
    >"$tmp/big.txt"
# One very long line with the match at the very end.
awk 'BEGIN { for (i = 0; i < 100000; i++) printf "x"; print " needle tail" }' \
    >"$tmp/longline.txt"

# Corpus generation must have worked: an empty fixture (awk
# missing, disk full) would otherwise turn into misleading case
# failures -- or worse, a no-match case passing on an empty file.
for _f in a.txt case.txt smart.txt latin1.txt bangla.txt classes.txt \
    invalid.txt dash.txt nonl.txt big.txt longline.txt \
    tree/x.rs tree/sub/z.rs tree/y.py tree/page.html \
    glob/UP.TXT glob/low.txt; do
    if [ ! -s "$tmp/$_f" ]; then
        echo "FAIL wired_cases: corpus fixture missing/empty: $_f" >&2
        echo "WIRED CASES 0/1"
        exit 1
    fi
done

cd "$tmp" || {
    echo "FAIL wired_cases: cannot cd to temp corpus: $tmp" >&2
    echo "WIRED CASES 0/1"
    exit 1
}

# --- helpers ----------------------------------------------------------
# Every helper records exactly one PASS or FAIL. Except for
# check_stdin, stdin is /dev/null so a missing pattern can never
# block on a terminal.

dump_capped() {
    # dump_capped <file>: first 4096 bytes, so a failing long-line
    # case cannot dump 100 KB into the CI log. The cap is noted
    # when it bites; the comparison itself is always byte-exact.
    head -c 4096 "$1" 2>/dev/null
    _sz=$(wc -c <"$1" 2>/dev/null || echo 0)
    if [ "$_sz" -gt 4096 ]; then
        echo "... [truncated: $_sz bytes total]"
    fi
}

report_fail() {
    # report_fail <name> <want-exit> <got-exit>
    echo "FAIL wired_cases/$1: exit $3, expected $2"
    echo "--- expected stdout ---"
    dump_capped "$tmp/exp"
    echo "--- actual stdout ---"
    dump_capped "$tmp/out"
    echo "--- actual stderr ---"
    dump_capped "$tmp/err"
    echo "--- end ---"
    fail=$((fail + 1))
}

# check_exact <name> <want-exit> <args...>
# Expected stdout must already be in "$tmp/exp"; compared byte-exact.
check_exact() {
    _name=$1
    _want=$2
    shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -ne "$_want" ] || [ -s "$tmp/err" ] || ! cmp -s "$tmp/exp" "$tmp/out"; then
        report_fail "$_name" "$_want" "$_code"
    else
        echo "PASS wired_cases/$_name"
        pass=$((pass + 1))
    fi
}

# check_sorted <name> <want-exit> <args...>
# Like check_exact, but both sides are sorted first (directory
# walk order is not part of the contract).
check_sorted() {
    _name=$1
    _want=$2
    shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    sort "$tmp/exp" >"$tmp/exp.sorted"
    sort "$tmp/out" >"$tmp/out.sorted"
    if [ "$_code" -ne "$_want" ] || [ -s "$tmp/err" ] || ! cmp -s "$tmp/exp.sorted" "$tmp/out.sorted"; then
        report_fail "$_name" "$_want" "$_code"
    else
        echo "PASS wired_cases/$_name"
        pass=$((pass + 1))
    fi
}

# check_contains <name> <want-exit> <needle> <args...>
# Stdout must contain <needle> as a literal substring.
check_contains() {
    _name=$1
    _want=$2
    _needle=$3
    shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    printf 'stdout containing: %s\n' "$_needle" >"$tmp/exp"
    case "$(cat "$tmp/out")" in
        *"$_needle"*)
            if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ]; then
                echo "PASS wired_cases/$_name"
                pass=$((pass + 1))
            else
                report_fail "$_name" "$_want" "$_code"
            fi
            ;;
        *)
            report_fail "$_name" "$_want" "$_code"
            ;;
    esac
}

# check_error <name> <stderr-needle> <args...>
# An error: exit 2, nothing on stdout, stderr naming
# <stderr-needle> (empty needle asserts only exit + empty stdout
# + non-empty stderr).
check_error() {
    _name=$1
    _needle=$2
    shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    printf 'empty stdout, stderr containing: %s\n' "$_needle" >"$tmp/exp"
    case "$(cat "$tmp/err")" in
        *"$_needle"*)
            if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
                echo "PASS wired_cases/$_name"
                pass=$((pass + 1))
            else
                report_fail "$_name" 2 "$_code"
            fi
            ;;
        *)
            report_fail "$_name" 2 "$_code"
            ;;
    esac
}

# check_stdin <name> <want-exit> <args...>
# Input must already be in "$tmp/in", expected stdout in "$tmp/exp".
check_stdin() {
    _name=$1
    _want=$2
    shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" <"$tmp/in"
    _code=$?
    if [ "$_code" -ne "$_want" ] || [ -s "$tmp/err" ] || ! cmp -s "$tmp/exp" "$tmp/out"; then
        report_fail "$_name" "$_want" "$_code"
    else
        echo "PASS wired_cases/$_name"
        pass=$((pass + 1))
    fi
}

# --- streaming-shaped input -------------------------------------------
# Observable streaming contract only: stdin/'-' search, final
# unterminated line, empty input, matches after many lines / at
# the end of a long line, exact line number and byte offset after
# 5000 lines, and early-stop modes (-q/-m/-l) answering correctly.
# (Bounded memory itself is a bench/RSS claim, not pinned here.)
printf 'alpha needle\nplain\nneedle hay\n' >"$tmp/in"
printf 'alpha needle\nneedle hay\n' >"$tmp/exp"
check_stdin stream_stdin_match 0 'needle'
printf -- '-:alpha needle\n-:needle hay\n' >"$tmp/exp"
check_stdin stream_stdin_dash_path 0 'needle' -

printf 'plain\nlast needle' >"$tmp/in"
printf 'last needle\n' >"$tmp/exp"
check_stdin stream_stdin_no_trailing_newline 0 'needle'

: >"$tmp/in"
: >"$tmp/exp"
check_stdin stream_stdin_empty_no_match 1 'needle'

printf 'needle one\nneedle two\nneedle three\n' >"$tmp/in"
printf '3\n' >"$tmp/exp"
check_stdin stream_stdin_count 0 -c 'needle'

printf 'needle one\nneedle two\nneedle three\n' >"$tmp/in"
printf 'needle one\nneedle two\n' >"$tmp/exp"
check_stdin stream_stdin_max_count 0 -m 2 'needle'

printf 'nonl.txt:first needle\n' >"$tmp/exp"
check_exact stream_file_no_trailing_newline 0 'needle' nonl.txt

: >"$tmp/exp"
check_exact stream_empty_file_no_match 1 'needle' empty.txt

printf 'big.txt:5001:needle end\n' >"$tmp/exp"
check_exact stream_many_lines_line_number 0 -n 'needle' big.txt

printf 'big.txt:35000:needle end\n' >"$tmp/exp"
check_exact stream_many_lines_byte_offset 0 -b 'needle' big.txt

printf 'big.txt:1\n' >"$tmp/exp"
check_exact stream_many_lines_count 0 -c 'needle' big.txt

# Byte-exact, not just "contains the tail": a truncated or
# re-wrapped long line must fail. (report_fail caps its dump.)
awk 'BEGIN { printf "longline.txt:"; for (i = 0; i < 100000; i++) printf "x"; print " needle tail" }' \
    >"$tmp/exp"
check_exact stream_long_line_match_at_end 0 'needle' longline.txt

: >"$tmp/exp"
check_exact stream_quiet_match 0 -q 'needle' big.txt
check_exact stream_quiet_no_match 1 -q 'zzz_no_such_needle' big.txt

printf 'a.txt:alpha needle beta\n' >"$tmp/exp"
check_exact stream_max_count_one 0 -m 1 'needle' a.txt

# --- Unicode subset -----------------------------------------------------
# UTF-8 literals match byte-exactly, -w sees the ASCII word inside
# non-ASCII surroundings, invalid bytes do not hide a later match,
# and the \p{L}/\p{N} subset ranges work on ASCII. Full tables,
# Greek/Cyrillic folding and script properties are NOT pinned:
# they are R19, still missing.
printf 'bangla.txt:\340\246\254\340\246\276\340\246\202\340\246\262\340\246\276 needle \340\246\254\340\246\276\340\246\202\340\246\262\340\246\276\n' \
    >"$tmp/exp"
check_exact unicode_bangla_literal_line 0 'needle' bangla.txt
check_exact unicode_word_needle_in_bangla 0 -w 'needle' bangla.txt

printf 'classes.txt:abc\nclasses.txt:def\n' >"$tmp/exp"
check_exact unicode_class_letter_subset 0 -o '\p{L}+' classes.txt

printf 'classes.txt:123\n' >"$tmp/exp"
check_exact unicode_class_number_subset 0 -o '\p{N}+' classes.txt

check_contains unicode_invalid_utf8_line_still_matches 0 'needle here' \
    'needle' invalid.txt

# --- case handling ------------------------------------------------------
printf 'case.txt:Needle one\ncase.txt:NEEDLE two\ncase.txt:needle three\n' \
    >"$tmp/exp"
check_exact icase_short 0 -i 'needle' case.txt
check_exact icase_long 0 --ignore-case 'NEEDLE' case.txt
check_exact icase_inline_flag 0 '(?i)needle' case.txt
check_exact icase_fixed_strings 0 -F -i 'needle' case.txt

# Latin-1 folding is the wired subset: é matches É under -i.
printf 'latin1.txt:caf\303\251 needle\nlatin1.txt:CAF\303\211 needle\n' \
    >"$tmp/exp"
cafe=$(printf 'caf\303\251')
check_exact icase_latin1_fold 0 -i "$cafe" latin1.txt

# Smart case: all-lowercase pattern is insensitive, a pattern
# with an uppercase literal is sensitive.
printf 'smart.txt:Hello there\nsmart.txt:hello there\nsmart.txt:HELLO there\n' \
    >"$tmp/exp"
check_exact smart_case_lower_insensitive 0 -S 'hello' smart.txt

printf 'smart.txt:Hello there\n' >"$tmp/exp"
check_exact smart_case_upper_sensitive 0 -S 'Hello' smart.txt

# Last case directive wins, in both orders.
printf 'case.txt:needle three\n' >"$tmp/exp"
check_exact icase_then_sensitive_wins 0 -i -s 'needle' case.txt

printf 'case.txt:Needle one\ncase.txt:NEEDLE two\ncase.txt:needle three\n' \
    >"$tmp/exp"
check_exact sensitive_then_icase_wins 0 -s -i 'needle' case.txt

: >"$tmp/exp"
check_exact icase_no_match 1 -i 'zzz_no_such_needle' case.txt

# --- PCRE2: honest exit 2, never approximation --------------------------
# Lookaround and backreferences under -P/--pcre2 are refused:
# exit 2, empty stdout, a message on stderr, no search. The same
# syntax without -P is a subset-engine parse error, also exit 2.
check_error pcre2_lookahead_exit2 '' -P 'needle(?= hay)' a.txt
check_error pcre2_negative_lookahead_exit2 '' --pcre2 'needle(?! hay)' a.txt
check_error pcre2_lookbehind_exit2 '' -P '(?<=alpha )needle' a.txt
check_error pcre2_backreference_exit2 '' -P '(needle) \1' a.txt
check_error pcre2_bundled_short_exit2 '' -Pn 'needle(?= hay)' a.txt
check_error default_engine_lookahead_exit2 '' 'needle(?= hay)' a.txt

# But -P itself is accepted: a pattern the subset engine can run
# still searches (README: "-P/--pcre2: accepted; lookaround/
# backreferences error exit 2 -- not faked. Other patterns run").
# Refusing every -P invocation would pass the cases above.
printf 'a.txt:alpha needle beta\na.txt:needle hay\n' >"$tmp/exp"
check_exact pcre2_plain_pattern_runs 0 -P 'needle' a.txt

# --- file types ---------------------------------------------------------
printf 'tree/sub/z.rs\ntree/x.rs\n' >"$tmp/exp"
check_sorted type_rust_only 0 -t rust -l 'needle' tree

printf 'tree/y.py\n' >"$tmp/exp"
check_sorted type_python_long_form 0 --type py -l 'needle' tree

# Exact set, not just "py is present": -T rust must also drop
# both .rs files (and keep the .html one).
printf 'tree/page.html\ntree/y.py\n' >"$tmp/exp"
check_sorted type_not_rust_keeps_py 0 -T rust -l 'needle' tree

printf 'tree/page.html\n' >"$tmp/exp"
check_sorted type_add_custom 0 --type-add 'web:*.html' -t web -l 'needle' tree

check_contains type_list_rust 0 'rust:' --type-list
check_contains type_list_glob 0 '*.rs' --type-list

check_error type_unknown_exit2 '' -t nosuchtype_xyz 'needle' tree
check_error type_missing_arg_exit2 '' -t

# --- flag surface -------------------------------------------------------
check_error flag_unknown_exit2 '' --bogus-flag-xyz 'needle' a.txt
check_error flag_max_count_missing_arg_exit2 '' --max-count

# '--' ends flag parsing: a pattern may start with '-'.
printf 'dash.txt:-needle dash\n' >"$tmp/exp"
check_exact flag_double_dash_pattern 0 -- '-needle' dash.txt

# -e supplies the pattern explicitly (same dash-leading pattern).
check_exact flag_dash_e_pattern 0 -e '-needle' dash.txt

# Bundled shorts: -in is -i plus -n.
printf 'case.txt:1:Needle one\ncase.txt:2:NEEDLE two\ncase.txt:3:needle three\n' \
    >"$tmp/exp"
check_exact flag_bundled_shorts 0 -in 'needle' case.txt

# --iglob matches extensions case-insensitively; -g does not.
printf 'glob/UP.TXT\nglob/low.txt\n' >"$tmp/exp"
check_sorted flag_iglob_case_insensitive 0 --iglob '*.txt' -l 'needle' glob

printf 'glob/low.txt\n' >"$tmp/exp"
check_sorted flag_glob_case_sensitive 0 -g '*.txt' -l 'needle' glob

# --- summary ------------------------------------------------------------
total=$((pass + fail))
echo "WIRED CASES $pass/$total"
if [ "$fail" -ne 0 ]; then
    exit 1
fi
exit 0
