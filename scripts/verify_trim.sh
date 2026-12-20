#!/bin/sh
# verify_trim.sh -- Step 6 trim/max-columns verification:
# --trim/--no-trim, -M/--max-columns and
# --max-columns-preview/--no-max-columns-preview, alone and
# composed. Distinct from the rg-diff scripts: no rg at run
# time, expected stdout hardcoded (cross-checked rg 14.1.0,
# src/st4_trim.prr, src/st3_max_columns.prr).
#
# Pinned semantics: trim strips leading ASCII whitespace
# (space/tab/VT/FF; NBSP kept) from printed match, context,
# inverted and passthru lines only -- searching, --column,
# -b, JSON text and trailing whitespace are untouched, an
# all-whitespace line prints empty; -o/-c/-l are unaffected;
# --replace/--vimgrep lines are trimmed; last of
# --trim/--no-trim wins. Max-columns: 0/absent = unlimited,
# preview alone is inert; the decision length is the printed
# line's BYTE length including its terminator (so "abcde\n"
# needs -M6, "abcd" with no newline fits -M4, a multibyte
# line is measured in bytes), measured AFTER trimming;
# overlong lines print "[Omitted long matching line]" (or
# "...context line]"), except modes that know the match
# count (--column/--vimgrep/--replace) print "[Omitted long
# line with N matches]" (N=1 keeps "matches"). Preview shows
# the first NUM graphemes plus " [... omitted end of long
# line]", or " [... N more match(es)]" when the count is
# known (-o: "0 more matches"); last preview flag wins,
# repeated -M is last-wins, +5/05/bundled/long forms legal.
# JSON ignores both flags. Invalid/missing/overflowing -M
# values, =value on the boolean flags and --no-max-columns
# are exit 2 with empty stdout.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_trim.sh
#   sh scripts/verify_trim.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# RIPGREP_CONFIG_PATH is unset. Exit 0 = all passed, 1 = any
# failed or binary missing, 2 = usage error. Last line:
#   VERIFY TRIM <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_trim.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_trim: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_trim.sh [PRG]" >&2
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
            echo "FAIL verify_trim: PRG binary not executable: $PRG" >&2
            echo "VERIFY TRIM 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_trim: PRG binary not found: $PRG" >&2
            echo "VERIFY TRIM 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-trim.XXXXXX") || {
    echo "FAIL verify_trim: cannot create temp dir" >&2
    echo "VERIFY TRIM 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_trim: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY TRIM 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# a.txt: needle lines 2,3,5 (cols 7,9,5; line offsets 19,36,55).
printf '    hello world   \n\t\tfoo needle bar\nno lead needle\n   \n    needle tail' >"$tmp/a.txt"
# b.txt: byte lengths incl. newline 11,6,5,21,6,7.
printf 'abcdefghij\nabcde\nabcd\nabcdef needle needle\nshort\nneedle\n' >"$tmp/b.txt"
printf '  ctxbefore-long\n    needle mid\n\tctxafter-long\n' >"$tmp/c.txt"
printf '          abcd\n          abcde\n    abcdef needle\n' >"$tmp/t.txt"
printf '\013\014\302\240needle vtff\n\302\240needle nbsp\n\303\251\303\251\303\251\303\251\303\251 needle\n' >"$tmp/u.txt"
printf '    needle\r\n\tabcd\r\n' >"$tmp/cr.txt"
printf '   \nneedle\n' >"$tmp/w.txt"
printf 'abcd' >"$tmp/nonl.txt"
printf 'abcde' >"$tmp/nonl5.txt"
for f in a.txt b.txt c.txt t.txt u.txt cr.txt w.txt nonl.txt nonl5.txt; do
    if [ ! -s "$tmp/$f" ]; then
        echo "FAIL verify_trim: corpus fixture missing/empty: $f" >&2
        echo "VERIFY TRIM 0/1"
        exit 1
    fi
done
cd "$tmp" || {
    echo "FAIL verify_trim: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY TRIM 0/1"
    exit 1
}

pass=0
fail=0

# check <name> <want-exit> <expected-stdout> <args...>
# Expected uses \n/\r/\t escapes; byte-exact, stderr empty.
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_trim/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_trim/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat "$tmp/exp"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

check_stdin() {
    _name=$1; _want=$2; _exp=$3; _in=$4; shift 4
    printf '%b' "$_exp" >"$tmp/exp"
    printf '%b' "$_in" | "$PRG" "$@" >"$tmp/out" 2>"$tmp/err"
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_trim/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_trim/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat "$tmp/exp"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

# check_json: JSON ignores trim/max-columns; elapsed varies,
# so pin the untrimmed line text and absence of omission.
check_json() {
    "$PRG" --trim -M5 --json needle a.txt >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] \
        && grep -Fq '"text":"    needle tail"' "$tmp/out" \
        && ! grep -Fq 'Omitted' "$tmp/out"; then
        echo "PASS verify_trim/json_ignores_both"
        pass=$((pass + 1))
    else
        echo "FAIL verify_trim/json_ignores_both: exit $_code (want 0)"
        cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

check_err() {
    _name=$1; shift
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        echo "PASS verify_trim/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_trim/$_name: exit $_code (want 2)"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

TRIM_A='a.txt:2:foo needle bar\na.txt:3:no lead needle\na.txt:5:needle tail\n'
RAW_A='a.txt:2:\t\tfoo needle bar\na.txt:3:no lead needle\na.txt:5:    needle tail\n'
OM='[Omitted long matching line]'
OC='[Omitted long context line]'
SUF=' [... omitted end of long line]'

# --- trim basics -----------------------------------------------------
check trim_basic        0 "$TRIM_A" -H -n --trim needle a.txt
check trim_off_default  0 "$RAW_A" -H -n needle a.txt
check trim_then_no      0 "$RAW_A" -H -n --trim --no-trim needle a.txt
check no_then_trim      0 "$TRIM_A" -H -n --no-trim --trim needle a.txt
check trim_no_match     1 '' -H -n --trim zzzqqq a.txt
check trim_column_kept  0 'a.txt:2:7:foo needle bar\na.txt:3:9:no lead needle\na.txt:5:5:needle tail\n' -H -n --trim --column needle a.txt
check trim_byteoff_kept 0 'a.txt:2:19:foo needle bar\na.txt:3:36:no lead needle\na.txt:5:55:needle tail\n' -H -n --trim -b needle a.txt
check trim_context      0 'c.txt-1-ctxbefore-long\nc.txt:2:needle mid\nc.txt-3-ctxafter-long\n' -H -n --trim -C1 needle c.txt
check trim_passthru     0 'c.txt-1-ctxbefore-long\nc.txt:2:needle mid\nc.txt-3-ctxafter-long\n' -H -n --trim --passthru needle c.txt
check trim_invert       0 'a.txt:1:hello world   \na.txt:4:\n' -H -n --trim -v needle a.txt
check trim_blank_context 0 'w.txt-1-\nw.txt:2:needle\n' -H -n --trim -C1 needle w.txt
check trim_only_matching 0 'a.txt:2:needle\na.txt:3:needle\na.txt:5:needle\n' -H -n --trim -o needle a.txt
check trim_count        0 'a.txt:3\n' -H -n --trim -c needle a.txt
check trim_files_with   0 'a.txt\n' -H -n --trim -l needle a.txt
check trim_replace      0 'a.txt:2:foo FOUND bar\na.txt:3:no lead FOUND\na.txt:5:FOUND tail\n' -H -n --trim -r FOUND needle a.txt
check trim_vimgrep      0 'a.txt:2:7:foo needle bar\na.txt:3:9:no lead needle\na.txt:5:5:needle tail\n' -H -n --trim --vimgrep needle a.txt
check trim_search_raw_anchor 1 '' -H -n --trim '^hello' a.txt
check trim_search_raw_lead   0 'a.txt:1:hello world   \n' -H -n --trim '^    hello' a.txt
check trim_spaces_pattern 0 'a.txt:1:hello world   \na.txt:4:\na.txt:5:needle tail\n' -H -n --trim '   ' a.txt
check trim_vtff_nbsp    0 'u.txt:1:\302\240needle vtff\nu.txt:2:\302\240needle nbsp\n' -H -n --trim 'needle (vtff|nbsp)' u.txt
check trim_crlf         0 'cr.txt:1:needle\r\n' -H -n --trim needle cr.txt
check trim_crlf_flag    0 'cr.txt:1:needle\r\n' -H -n --trim --crlf needle cr.txt
check_stdin trim_stdin  0 '1:needle long\n' '    needle long\n' --trim -n needle

# --- max-columns: boundary, forms, precedence ------------------------
PAT='abcd|needle|short'
B_M5="b.txt:1:$OM\nb.txt:2:$OM\nb.txt:3:abcd\nb.txt:4:$OM\nb.txt:5:$OM\nb.txt:6:$OM\n"
B_M6="b.txt:1:$OM\nb.txt:2:abcde\nb.txt:3:abcd\nb.txt:4:$OM\nb.txt:5:short\nb.txt:6:$OM\n"
B_ALL='b.txt:1:abcdefghij\nb.txt:2:abcde\nb.txt:3:abcd\nb.txt:4:abcdef needle needle\nb.txt:5:short\nb.txt:6:needle\n'
check maxcol_m5_terminator_counts 0 "$B_M5" -H -n -M5 "$PAT" b.txt
check maxcol_m6_boundary 0 "$B_M6" -H -n -M 6 "$PAT" b.txt
check maxcol_m0_unlimited 0 "$B_ALL" -H -n -M0 "$PAT" b.txt
check maxcol_long_eq    0 "$B_M5" -H -n --max-columns=5 "$PAT" b.txt
check maxcol_long_space 0 "$B_M5" -H -n --max-columns 5 "$PAT" b.txt
check maxcol_plus_value 0 "$B_M5" -H -n -M+5 "$PAT" b.txt
check maxcol_leading_zero 0 "$B_M5" -H -n -M05 "$PAT" b.txt
check maxcol_bundled    0 "$B_M5" -H -nM5 "$PAT" b.txt
check maxcol_repeat_to_zero 0 "$B_ALL" -H -n -M5 -M0 "$PAT" b.txt
check maxcol_repeat_to_five 0 "$B_M5" -H -n -M0 -M5 "$PAT" b.txt
check maxcol_no_newline_fits 0 'nonl.txt:1:abcd\n' -H -n -M4 abcd nonl.txt
check maxcol_no_newline_over 0 "nonl5.txt:1:$OM\n" -H -n -M4 abcd nonl5.txt
check maxcol_unicode_bytes 0 "u.txt:3:$OM\n" -H -n -M17 'é' u.txt
check maxcol_unicode_bytes_fit 0 'u.txt:3:ééééé needle\n' -H -n -M18 'é' u.txt
check maxcol_no_match   1 '' -H -n -M5 zzzqqq b.txt

# --- preview ---------------------------------------------------------
check preview_alone_inert 0 "$B_ALL" -H -n --max-columns-preview "$PAT" b.txt
check preview_m5        0 "b.txt:1:abcde$SUF\nb.txt:2:abcde$SUF\nb.txt:3:abcd\nb.txt:4:abcde$SUF\nb.txt:5:short$SUF\nb.txt:6:needl$SUF\n" -H -n -M5 --max-columns-preview "$PAT" b.txt
check preview_m6        0 "b.txt:1:abcdef$SUF\nb.txt:2:abcde\nb.txt:3:abcd\nb.txt:4:abcdef$SUF\nb.txt:5:short\nb.txt:6:needle$SUF\n" -H -n -M6 --max-columns-preview "$PAT" b.txt
check preview_then_no   0 "$B_M5" -H -n -M5 --max-columns-preview --no-max-columns-preview "$PAT" b.txt
check preview_no_then_yes 0 "b.txt:4:abcde$SUF\nb.txt:6:needl$SUF\n" -H -n -M5 --no-max-columns-preview --max-columns-preview needle b.txt
check preview_unicode_graphemes 0 "u.txt:3:ééééé$SUF\n" -H -n -M5 --max-columns-preview 'é' u.txt
check preview_no_newline 0 "nonl5.txt:1:abcd$SUF\n" -H -n -M4 --max-columns-preview abcd nonl5.txt

# --- max-columns mode interactions -----------------------------------
check maxcol_context    0 "c.txt-1-$OC\nc.txt:2:$OM\nc.txt-3-$OC\n" -H -n -M5 -C1 needle c.txt
check preview_context   0 "c.txt-1-  ctx$SUF\nc.txt:2:    n$SUF\nc.txt-3-\tctxa$SUF\n" -H -n -M5 --max-columns-preview -C1 needle c.txt
check maxcol_only_matching 0 "b.txt:4:$OM\nb.txt:4:$OM\nb.txt:6:$OM\n" -H -n -M5 -o needle b.txt
check preview_only_matching 0 'b.txt:4:needl [... 0 more matches]\nb.txt:4:needl [... 0 more matches]\nb.txt:6:needl [... 0 more matches]\n' -H -n -M5 --max-columns-preview -o needle b.txt
check maxcol_column_count 0 'b.txt:4:8:[Omitted long line with 2 matches]\nb.txt:6:1:[Omitted long line with 1 matches]\n' -H -n -M5 --column needle b.txt
check preview_column_count 0 'b.txt:4:8:abcde [... 2 more matches]\nb.txt:6:1:needl [... 0 more matches]\n' -H -n -M5 --max-columns-preview --column needle b.txt
check maxcol_replace_count 0 'b.txt:4:[Omitted long line with 2 matches]\nb.txt:6:FOUND\n' -H -n -M5 -r FOUND needle b.txt
check preview_replace_count 0 'b.txt:4:abcde [... 2 more matches]\nb.txt:6:FOUND\n' -H -n -M5 --max-columns-preview -r FOUND needle b.txt
check maxcol_vimgrep_count 0 'b.txt:4:8:[Omitted long line with 2 matches]\nb.txt:4:15:[Omitted long line with 2 matches]\nb.txt:6:1:[Omitted long line with 1 matches]\n' -H -n -M5 --vimgrep needle b.txt
check maxcol_count_unaffected 0 'b.txt:2\n' -H -n -M5 -c needle b.txt
check maxcol_files_unaffected 0 'b.txt\n' -H -n -M5 -l needle b.txt
check maxcol_invert     0 "b.txt:1:$OM\nb.txt:2:$OM\nb.txt:3:abcd\nb.txt:5:$OM\n" -H -n -M5 -v needle b.txt
check maxcol_passthru   0 "b.txt:1:$OM\nb.txt:2:$OM\nb.txt:3:abcd\nb.txt:4:$OM\nb.txt:5:$OM\nb.txt:6:$OM\n" -H -n -M5 --passthru "$PAT" b.txt
check_stdin maxcol_stdin 0 "1:$OM\n" 'needle longlong\n' -M5 -n needle

# --- trim + max-columns composition ----------------------------------
check trim_maxcol_measured_after_trim 0 "t.txt:1:abcd\nt.txt:2:$OM\nt.txt:3:$OM\n" -H -n --trim -M5 abcd t.txt
check trim_maxcol_m4    0 "t.txt:1:$OM\nt.txt:2:$OM\nt.txt:3:$OM\n" -H -n --trim -M4 abcd t.txt
check notrim_maxcol_m5  0 "t.txt:1:$OM\nt.txt:2:$OM\nt.txt:3:$OM\n" -H -n -M5 abcd t.txt
check trim_preview_from_trimmed 0 "t.txt:1:abcd\nt.txt:2:abcde$SUF\nt.txt:3:abcde$SUF\n" -H -n --trim -M5 --max-columns-preview abcd t.txt
check trim_maxcol_column_count 0 't.txt:3:12:[Omitted long line with 1 matches]\n' -H -n --trim -M5 --column needle t.txt
check trim_preview_column_count 0 't.txt:3:12:abcde [... 1 more match]\n' -H -n --trim -M5 --max-columns-preview --column needle t.txt
check trim_preview_context 0 "c.txt-1-ctxbe$SUF\nc.txt:2:needl$SUF\nc.txt-3-ctxaf$SUF\n" -H -n --trim -M5 --max-columns-preview -C1 needle c.txt
check trim_blank_fits_m1 0 'w.txt:1:\n' -H -n --trim -M1 '   ' w.txt
check trim_maxcol_crlf_m6 0 'cr.txt:2:abcd\r\n' -H -n --trim -M6 abcd cr.txt
check trim_maxcol_crlf_m5 0 "cr.txt:2:$OM\n" -H -n --trim -M5 abcd cr.txt
check_stdin trim_preview_stdin 0 "1:needl$SUF\n" '    needle longlong\n' --trim -M5 --max-columns-preview -n needle
check_json

# --- errors ------------------------------------------------------------
check_err err_maxcol_negative -H -n -M -1 needle b.txt
check_err err_maxcol_alpha    -H -n -M x needle b.txt
check_err err_maxcol_trailing_junk -H -n -M 5x needle b.txt
check_err err_maxcol_empty_eq -H -n --max-columns= needle b.txt
check_err err_maxcol_missing  -H -n --max-columns
check_err err_maxcol_overflow -H -n -M 99999999999999999999 needle b.txt
check_err err_trim_eq_value   -H -n --trim=true needle b.txt
check_err err_no_trim_eq_value -H -n --no-trim=true needle b.txt
check_err err_preview_eq_value -H -n --max-columns-preview=true needle b.txt
check_err err_no_preview_eq_value -H -n --no-max-columns-preview=true needle b.txt
check_err err_no_max_columns  -H -n --no-max-columns needle b.txt

total=$((pass + fail))
echo "VERIFY TRIM $pass/$total"
[ "$fail" -eq 0 ]
