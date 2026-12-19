#!/bin/sh
# step3_cases.sh -- standalone Step 3 flag test cases for pirbaba-ripgrep.
#
# Covers the Step 3 surface: -r/--replace (capture expansion per
# docs/step3/replace-json.md), --json, --color/--colors, --column,
# -b/--byte-offset, --vimgrep, --heading/--no-heading,
# -H/--with-filename, -I/--no-filename, -t/-T/--type-list/--type-add,
# --files, --files-without-match, --count-matches, -e/-f patterns,
# --max-depth, --max-filesize, -M/--max-columns(-preview),
# --sort/--sortr, -j/--threads, --crlf, -U/--multiline, and the
# Step 3 regex syntax (lazy quantifiers, POSIX classes).
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/step3_cases.sh
#   sh scripts/step3_cases.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep in the repo root (parent of
# scripts/). A relative PRG with a slash is resolved against the
# caller's working directory; a bare name is left for PATH lookup.
# An optional positional argument overrides PRG.
#
# The script creates its own temp corpus, asserts exit codes and
# stdout (byte-exact where the output contract is pinned, substring
# where it is not: JSON stats, colour codes, heading layout), and
# prints one PASS/FAIL line per case plus a summary with counts.
# Exit status: 0 if every case passed, 1 if any case failed or the
# binary is missing/not executable, 2 on usage error.
#
# Output contract assumed (Steps 1-2, tests/cases/): file matches
# print "path:text" ("path:lineno:text" with -n), -o prints
# "path:match" per match, stdin prints bare text, context lines
# print "path-lineno-text" with -n. Exit codes: 0 match, 1 no
# match, 2 error.

set -u

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/step3_cases.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "step3_cases: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/step3_cases.sh [PRG]" >&2
    exit 2
fi
if [ "$#" -eq 1 ]; then
    PRG=$1
fi

# Repo root = parent of the directory holding this script, so the
# default binary path is the same no matter where the caller runs
# this from. Resolve PRG before cd-ing into the temp corpus.
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 2
repo_root=$(dirname -- "$script_dir")

if [ -z "${PRG:-}" ]; then
    PRG="$repo_root/pirbaba-ripgrep"
else
    case "$PRG" in
        /*) ;;                       # absolute: keep as is
        */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
        *) ;;                        # bare name: PATH lookup
    esac
fi

case "$PRG" in
    */*)
        if [ ! -x "$PRG" ]; then
            echo "FAIL step3_cases: PRG binary not executable: $PRG" >&2
            echo "step3_cases: PASS=0 FAIL=1 TOTAL=1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL step3_cases: PRG binary not found: $PRG" >&2
            echo "step3_cases: PASS=0 FAIL=1 TOTAL=1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step3.XXXXXX") || {
    echo "FAIL step3_cases: cannot create temp dir" >&2
    exit 1
}
trap 'rm -rf "$tmp"' EXIT INT TERM

pass=0
fail=0
esc=$(printf '\033')

# --- corpus -----------------------------------------------------------
# a.txt offsets: line 1 at byte 0 ("alpha needle beta", needle at
# column 7 / start 6), line 2 at byte 18, line 3 at byte 37.
printf 'alpha needle beta\nsecond NEEDLE line\nneedle needle\nplain\n' >"$tmp/a.txt"
printf 'abc needle x\nzz needle\n' >"$tmp/col.txt"
printf 'foo bar\n' >"$tmp/swap.txt"
printf 'id=123 id=45\n' >"$tmp/id.txt"
printf 'aaa\n' >"$tmp/lazy.txt"
printf 'nothing here\nquiet\n' >"$tmp/d.txt"
printf 'say "hi" \\ needle\n' >"$tmp/quote.txt"
printf 'alpha\nbeta\n' >"$tmp/multi.txt"
printf 'needle\r\nother\r\n' >"$tmp/crlf.txt"
printf 'needle\n\nplain\n' >"$tmp/pats.txt"
printf 'a.c and x+y\nabc xxy\n' >"$tmp/fixed.txt"
printf 'start needle %s end\n' \
    '0123456789012345678901234567890123456789' >"$tmp/long.txt"

mkdir -p "$tmp/tree/sub" "$tmp/sizes"
printf 'needle in rust\n' >"$tmp/tree/x.rs"
printf 'needle in python\n' >"$tmp/tree/y.py"
printf 'needle in page\n' >"$tmp/tree/page.html"
printf 'needle deep\n' >"$tmp/tree/sub/z.rs"
printf 'needle hidden\n' >"$tmp/tree/.hidden.txt"
printf 'needle\000binary\n' >"$tmp/tree/bin.dat"
printf 'needle small\n' >"$tmp/sizes/small.txt"
printf 'needle big %s\n' \
    '012345678901234567890123456789012345678901234567890123456789' \
    >"$tmp/sizes/big.txt"

cd "$tmp" || {
    echo "FAIL step3_cases: cannot cd to temp corpus: $tmp" >&2
    exit 1
}

# --- helpers ----------------------------------------------------------
# Every helper runs "$PRG" with stdin from /dev/null (so a missing
# pattern can never block on a terminal), captures stdout/stderr to
# files, and records exactly one PASS or FAIL.

report_fail() {
    # report_fail <name> <want-exit> <got-exit>
    echo "FAIL step3_cases/$1: exit $3, expected $2"
    echo "--- expected stdout ---"
    cat "$tmp/exp"
    echo "--- actual stdout ---"
    cat "$tmp/out"
    echo "--- actual stderr ---"
    cat "$tmp/err"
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
    if [ "$_code" -ne "$_want" ] || ! cmp -s "$tmp/exp" "$tmp/out"; then
        report_fail "$_name" "$_want" "$_code"
    else
        echo "PASS step3_cases/$_name"
        pass=$((pass + 1))
    fi
}

# check_sorted <name> <want-exit> <args...>
# Like check_exact, but both sides are sorted (LC_ALL=C) first: for
# modes whose contract is the file set, not the traversal order.
check_sorted() {
    _name=$1
    _want=$2
    shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    LC_ALL=C sort "$tmp/exp" >"$tmp/exp.sorted"
    LC_ALL=C sort "$tmp/out" >"$tmp/out.sorted"
    if [ "$_code" -ne "$_want" ] || ! cmp -s "$tmp/exp.sorted" "$tmp/out.sorted"; then
        report_fail "$_name" "$_want" "$_code"
    else
        echo "PASS step3_cases/$_name"
        pass=$((pass + 1))
    fi
}

# check_contains <name> <want-exit> <needle> <args...>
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
            if [ "$_code" -eq "$_want" ]; then
                echo "PASS step3_cases/$_name"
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

# check_not_contains <name> <want-exit> <needle> <args...>
check_not_contains() {
    _name=$1
    _want=$2
    _needle=$3
    shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    printf 'stdout NOT containing: %s\n' "$_needle" >"$tmp/exp"
    case "$(cat "$tmp/out")" in
        *"$_needle"*)
            report_fail "$_name" "$_want" "$_code"
            ;;
        *)
            if [ "$_code" -eq "$_want" ]; then
                echo "PASS step3_cases/$_name"
                pass=$((pass + 1))
            else
                report_fail "$_name" "$_want" "$_code"
            fi
            ;;
    esac
}

# assert_out <name> <want-exit> <got-exit> <needle>
# For cases that must run the binary themselves (stdin, line counts):
# asserts the exit code and that "$tmp/out" contains <needle>
# (an empty needle asserts only the exit code).
assert_out() {
    printf 'stdout containing: %s\n' "$4" >"$tmp/exp"
    case "$(cat "$tmp/out")" in
        *"$4"*)
            if [ "$3" -eq "$2" ]; then
                echo "PASS step3_cases/$1"
                pass=$((pass + 1))
            else
                report_fail "$1" "$2" "$3"
            fi
            ;;
        *)
            report_fail "$1" "$2" "$3"
            ;;
    esac
}

# --- --help mentions the Step 3 flags ---------------------------------
"$PRG" --help >"$tmp/out" 2>"$tmp/err" </dev/null
code=$?
help_ok=1
for flag in --replace --json --color --column --vimgrep --heading \
            --type-list --files --files-without-match --count-matches \
            --max-depth --sort; do
    case "$(cat "$tmp/out")" in
        *"$flag"*) ;;
        *) help_ok=0 ;;
    esac
done
printf '%s\n' 'help mentioning every Step 3 flag' >"$tmp/exp"
if [ "$code" -eq 0 ] && [ "$help_ok" -eq 1 ]; then
    echo "PASS step3_cases/help_mentions_step3_flags"
    pass=$((pass + 1))
else
    report_fail help_mentions_step3_flags 0 "$code"
fi

# --- -r / --replace ---------------------------------------------------
printf 'a.txt:alpha [needle] beta\na.txt:[needle] [needle]\n' >"$tmp/exp"
check_exact replace_group1 0 -r '[$1]' '(needle)' a.txt

printf 'swap.txt:bar foo\n' >"$tmp/exp"
check_exact replace_swap_groups 0 -r '$2 $1' '(foo) (bar)' swap.txt

printf 'a.txt:alpha $needle beta\na.txt:$needle $needle\n' >"$tmp/exp"
check_exact replace_dollar_dollar 0 -r '$$$0' 'needle' a.txt

# Longest name wins: $1a is the (unknown) group named "1a", so it
# expands to empty; ${1}a is group 1 followed by a literal a.
printf 'a.txt:alpha  beta\na.txt: \n' >"$tmp/exp"
check_exact replace_longest_name 0 -r '$1a' '(needle)' a.txt

printf 'a.txt:alpha needlea beta\na.txt:needlea needlea\n' >"$tmp/exp"
check_exact replace_braced_group 0 -r '${1}a' '(needle)' a.txt

# Unknown group expands to empty, never an error.
printf 'a.txt:alpha <> beta\na.txt:<> <>\n' >"$tmp/exp"
check_exact replace_unknown_group 0 -r '<$9>' '(needle)' a.txt

# A trailing $ that starts no valid reference prints literally.
printf 'a.txt:alpha X$ beta\na.txt:X$ X$\n' >"$tmp/exp"
check_exact replace_trailing_dollar 0 --replace 'X$' 'needle' a.txt

printf 'a.txt:alpha X beta\na.txt:X X\n' >"$tmp/exp"
check_exact replace_long_equals_form 0 --replace=X 'needle' a.txt

# -o -r prints only the expanded replacement, one per match.
printf 'id.txt:123\nid.txt:45\n' >"$tmp/exp"
check_exact replace_only_matching 0 -o -r '$1' 'id=([0-9]+)' id.txt

# Context lines are printed unreplaced; only matched lines change.
printf 'a.txt:1:alpha X beta\na.txt-2-second NEEDLE line\na.txt:3:X X\na.txt-4-plain\n' >"$tmp/exp"
check_exact replace_context_unreplaced 0 -n -A 1 -r 'X' 'needle' a.txt

: >"$tmp/exp"
check_exact replace_no_match 1 -r 'X' 'zzz_no_such_needle' a.txt

: >"$tmp/exp"
check_exact replace_missing_arg 2 -r

# Replacement rewrites printed output only; the file is untouched.
cp a.txt "$tmp/a.before"
"$PRG" -r 'X' 'needle' a.txt >"$tmp/out" 2>"$tmp/err" </dev/null
code=$?
printf '%s\n' 'a.txt byte-identical after -r' >"$tmp/exp"
if [ "$code" -eq 0 ] && cmp -s "$tmp/a.before" a.txt; then
    echo "PASS step3_cases/replace_file_unchanged"
    pass=$((pass + 1))
else
    report_fail replace_file_unchanged 0 "$code"
fi

# --- --json -----------------------------------------------------------
# Schema substrings only: elapsed/bytes_printed are run-dependent
# and must not be pinned (docs/step3/replace-json.md section 2.4).
check_contains json_begin 0 '"type":"begin"' --json 'needle' a.txt
check_contains json_match_event 0 '"type":"match"' --json 'needle' a.txt
check_contains json_end 0 '"type":"end"' --json 'needle' a.txt
check_contains json_summary 0 '"type":"summary"' --json 'needle' a.txt
check_contains json_line_number 0 '"line_number":1' --json 'needle' a.txt
check_contains json_submatch_start 0 '"start":6' --json 'needle' a.txt
check_contains json_submatch_end 0 '"end":12' --json 'needle' a.txt
check_contains json_absolute_offset 0 '"absolute_offset":0' --json 'needle' a.txt
check_contains json_path_text 0 '"path":{"text":"a.txt"}' --json 'needle' a.txt
check_contains json_context_event 0 '"type":"context"' --json -A 1 'needle' a.txt
check_contains json_replace_field 0 '"replacement":{"text":"X"}' \
    --json -r 'X' 'needle' a.txt
check_contains json_escapes_quote 0 '\"hi\"' --json 'needle' quote.txt

# Zero matches: summary is the only message, exit 1.
"$PRG" --json 'zzz_no_such_needle' a.txt >"$tmp/out" 2>"$tmp/err" </dev/null
code=$?
lines=$(wc -l <"$tmp/out")
lines=$(printf '%s' "$lines" | tr -d ' ')
printf '%s\n' 'exactly one JSON line (summary only)' >"$tmp/exp"
if [ "$code" -eq 1 ] && [ "$lines" -eq 1 ]; then
    assert_out json_zero_match_summary_only 1 "$code" '"type":"summary"'
else
    report_fail json_zero_match_summary_only 1 "$code"
fi

# Stdin path is "<stdin>" in rg JSON.
printf 'alpha needle\n' | "$PRG" --json 'needle' >"$tmp/out" 2>"$tmp/err"
code=$?
assert_out json_stdin_path_null 0 "$code" '"path":{"text":"<stdin>"}'

# Mode-flag conflict is a usage error, not silently ignored
# (documented divergence, replace-json.md section 4.4).
: >"$tmp/exp"
check_exact json_count_conflict 2 --json -c 'needle' a.txt

# --- --color / --colors ----------------------------------------------
check_contains color_always_has_esc 0 "$esc" --color=always 'needle' col.txt
check_contains color_ansi_has_esc 0 "$esc" --color=ansi 'needle' col.txt
check_not_contains color_never_no_esc 0 "$esc" --color=never 'needle' col.txt
check_not_contains color_auto_piped_no_esc 0 "$esc" --color=auto 'needle' col.txt

printf 'col.txt:abc needle x\ncol.txt:zz needle\n' >"$tmp/exp"
check_exact color_never_exact 0 --color=never 'needle' col.txt

check_contains colors_match_fg_green 0 '32m' \
    --color=always --colors 'match:fg:green' 'needle' col.txt

: >"$tmp/exp"
check_exact color_invalid_value 2 --color=bogus 'needle' col.txt

# --- --column / -b / --vimgrep ---------------------------------------
printf 'col.txt:1:5:abc needle x\ncol.txt:2:4:zz needle\n' >"$tmp/exp"
check_exact column_with_line_number 0 -n --column 'needle' col.txt

# Field order is path:line:column:byte-offset:text; -b alone prints
# the line's byte offset (line 2 of a.txt starts at byte 18).
printf 'a.txt:0:alpha needle beta\na.txt:37:needle needle\n' >"$tmp/exp"
check_exact byte_offset_line 0 -b 'needle' a.txt

printf 'a.txt:1:0:alpha needle beta\na.txt:3:37:needle needle\n' >"$tmp/exp"
check_exact byte_offset_with_line_number 0 -n --byte-offset 'needle' a.txt

# --vimgrep: one path:line:col:text row per match, line repeated.
printf 'a.txt:1:7:alpha needle beta\na.txt:3:1:needle needle\na.txt:3:8:needle needle\n' >"$tmp/exp"
check_exact vimgrep_rows 0 --vimgrep 'needle' a.txt

# --- --heading / filename switches ------------------------------------
check_contains heading_path_line 0 'col.txt' --heading -n 'needle' col.txt
check_not_contains heading_no_path_prefix 0 'col.txt:1:' \
    --heading -n 'needle' col.txt
check_contains heading_line_text 0 '1:abc needle x' \
    --heading -n 'needle' col.txt

printf 'col.txt:1:abc needle x\ncol.txt:2:zz needle\n' >"$tmp/exp"
check_exact no_heading_exact 0 --no-heading -n 'needle' col.txt
check_exact with_filename_exact 0 -H -n 'needle' col.txt
check_exact with_filename_long 0 --with-filename -n 'needle' col.txt

printf 'abc needle x\nzz needle\n' >"$tmp/exp"
check_exact no_filename_exact 0 -I 'needle' col.txt
check_exact no_filename_long 0 --no-filename 'needle' col.txt

# --- file types: -t / -T / --type-list / --type-add -------------------
printf 'tree/sub/z.rs\ntree/x.rs\n' >"$tmp/exp"
check_sorted type_rust_only 0 -t rust -l 'needle' tree

printf 'tree/y.py\n' >"$tmp/exp"
check_sorted type_python_only 0 --type py -l 'needle' tree

check_contains type_not_rust_keeps_py 0 'tree/y.py' -T rust -l 'needle' tree
check_not_contains type_not_rust_drops_rs 0 'tree/x.rs' -T rust -l 'needle' tree

# Last matching type directive wins: -t rust -T rust selects nothing.
: >"$tmp/exp"
check_exact type_last_directive_wins 1 -t rust -T rust -l 'needle' tree

printf 'tree/page.html\n' >"$tmp/exp"
check_sorted type_add_custom 0 --type-add 'web:*.html' -t web -l 'needle' tree

check_contains type_list_rust 0 'rust:' --type-list
check_contains type_list_glob 0 '*.rs' --type-list

: >"$tmp/exp"
check_exact type_unknown 2 -t nosuchtype_xyz 'needle' tree

# --- --files / --files-without-match / --count-matches ----------------
# --files lists searchable files (hidden skipped, binary listed:
# contents are never read), no pattern needed.
printf 'tree/bin.dat\ntree/page.html\ntree/sub/z.rs\ntree/x.rs\ntree/y.py\n' >"$tmp/exp"
check_sorted files_listing 0 --files tree

printf 'd.txt\n' >"$tmp/exp"
check_exact files_without_match 0 --files-without-match 'needle' a.txt d.txt

: >"$tmp/exp"
check_exact files_without_match_none_left 1 \
    --files-without-match 'needle' a.txt col.txt

# Occurrences, not matching lines: a.txt has 3 (1 + 2 on line 3).
printf 'a.txt:3\n' >"$tmp/exp"
check_exact count_matches_occurrences 0 --count-matches 'needle' a.txt

# --- -e / -f patterns --------------------------------------------------
printf 'a.txt:alpha needle beta\na.txt:needle needle\na.txt:plain\n' >"$tmp/exp"
check_exact pattern_e_multiple 0 -e 'needle' -e 'plain' a.txt
check_exact pattern_file_blank_ignored 0 -f pats.txt a.txt

printf 'fixed.txt:a.c and x+y\n' >"$tmp/exp"
check_exact pattern_e_fixed_strings 0 -F -e 'a.c' -e 'x+y' fixed.txt

: >"$tmp/exp"
check_exact pattern_e_missing_arg 2 -e
check_exact pattern_file_missing 2 -f no_such_patterns.txt a.txt

# --- limits: --max-depth / --max-filesize / --max-columns -------------
printf 'tree/page.html\ntree/x.rs\ntree/y.py\n' >"$tmp/exp"
check_sorted max_depth_1 0 --max-depth 1 -l 'needle' tree

printf 'sizes/small.txt\n' >"$tmp/exp"
check_sorted max_filesize_bytes 0 --max-filesize 50 -l 'needle' sizes

# Suffix form parses (1K = 1024 bytes, both files fit under it).
printf 'sizes/big.txt\nsizes/small.txt\n' >"$tmp/exp"
check_sorted max_filesize_suffix 0 --max-filesize 1K -l 'needle' sizes

: >"$tmp/exp"
check_exact max_filesize_invalid 2 --max-filesize bogus 'needle' sizes

# Overlong matching line is omitted (exit still 0), not printed whole.
check_not_contains max_columns_omits_long_line 0 \
    '0123456789012345678901234567890123456789' \
    --max-columns 10 'needle' long.txt
check_contains max_columns_preview_prefix 0 'start' \
    -M 10 --max-columns-preview 'needle' long.txt

# --- --sort / --sortr / -j ---------------------------------------------
printf 'tree/page.html\ntree/sub/z.rs\ntree/x.rs\ntree/y.py\n' >"$tmp/exp"
check_exact sort_path_ascending 0 --sort path -l 'needle' tree

printf 'tree/y.py\ntree/x.rs\ntree/sub/z.rs\ntree/page.html\n' >"$tmp/exp"
check_exact sortr_path_descending 0 --sortr path -l 'needle' tree

: >"$tmp/exp"
check_exact sort_invalid_kind 2 --sort bogus -l 'needle' tree

printf 'tree/page.html\ntree/sub/z.rs\ntree/x.rs\ntree/y.py\n' >"$tmp/exp"
check_sorted threads_same_file_set 0 -j 2 -l 'needle' tree

# --- --crlf / -U / Step 3 regex syntax ---------------------------------
check_contains crlf_dollar_anchor 0 'needle' --crlf 'needle$' crlf.txt

"$PRG" -U 'alpha\nbeta' multi.txt >"$tmp/out" 2>"$tmp/err" </dev/null
code=$?
assert_out multiline_spans_lines 0 "$code" 'beta'

printf 'lazy.txt:a\nlazy.txt:a\nlazy.txt:a\n' >"$tmp/exp"
check_exact regex_lazy_quantifier 0 -o 'a+?' lazy.txt

printf 'id.txt:123\nid.txt:45\n' >"$tmp/exp"
check_exact regex_posix_class 0 -o '[[:digit:]]+' id.txt

# --- summary ------------------------------------------------------------
total=$((pass + fail))
echo "step3_cases: PASS=$pass FAIL=$fail TOTAL=$total"
if [ "$fail" -ne 0 ]; then
    echo "FAIL step3_cases ($fail of $total cases failed)"
    exit 1
fi
echo "PASS step3_cases"
exit 0
