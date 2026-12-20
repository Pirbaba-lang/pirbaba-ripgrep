#!/bin/sh
# verify_only.sh -- Step 6 only-matching / column / byte-offset
# verification: -o/--only-matching, --column, -b/--byte-offset
# and their interactions. Distinct from rg_diff.sh /
# step3_rg_diff_cases.sh / wired_rg_diff.sh (live rg diff, basic
# shapes), verify_stdin.sh (stdin labels), verify_context.sh
# (-o with context), verify_color.sh (colour/heading/vimgrep
# rows), verify_encoding.sh (transcoded coordinates) and
# verify_multiline.sh (spanning matches): here expected stdout
# is hardcoded byte-exact, no rg at run time, and the focus is
# coordinate arithmetic and mode precedence.
#
# Pinned contract is rg 14.1.0 parity (validated by running
# this script with PRG=rg: all cases pass):
#   - field order path:line:column:byte-offset:text; column is
#     1-based BYTE column of the (first) match -- a tab counts
#     1, a multi-byte UTF-8 char counts its bytes, no display
#     width; byte-offset is 0-based absolute offset of the
#     LINE start in line mode, of the MATCH start with -o.
#   - --column implies -n unless line numbers were explicitly
#     disabled (--no-line-number/-N, either order); -b alone
#     does not imply -n. -I suppresses only the path.
#   - -o prints one row per occurrence (adjacent/overlapping
#     scan is leftmost non-overlapping), preserving matched
#     case under -i/-S; -m caps matching LINES, so -m1 -o
#     still prints every occurrence on that line; -m0 is
#     no-match. Empty matches print empty rows at every
#     position incl. EOL, except an empty match immediately
#     after a non-empty match end is suppressed (a* on aaaa
#     is one row, on baa is empty-then-aa).
#   - context rows carry byte-offset but no column
#     (path-line-byteoff-text); inverted rows likewise have
#     no column (no match to point at), and -v -o prints the
#     whole inverted line. --count-matches/-c/-l/
#     --files-without-match ignore column/byte-offset, and
#     beat -o in either order (-c -o and -o -c both count
#     occurrences). --no-column/--no-byte-offset undo, last
#     wins, re-enabling works. --trim keeps original
#     column/byte-offset; --max-columns replaces the line
#     (with match count) or each -o row; --null terminates
#     the path with NUL, other fields stay colon-separated.
#   - value-taking forms are errors: --column=z, -o=z,
#     --only-matching=x, and --no-only-matching does not
#     exist; all exit 2 with empty stdout.
#
# Known prg divergences this exposes (by src/main.prr reading;
# these cases pin rg and will FAIL until fixed): --column does
# not imply -n (print_prefix2 gates line on flag 1 only);
# --no-column/--no-byte-offset/-N are unparsed (exit 2);
# output_mode_clear makes -o vs -c/-l/--count-matches/
# --files-without-match last-wins instead of count/files
# always winning; --trim shifts the byte-offset to the
# trimmed line start; --max-columns uses the wrong omitted
# text in line mode and is ignored by print_only; --null is
# honoured only for -l, not the path prefix; empty-match
# suppression after a non-empty match is not implemented in
# print_only (off = me + 1). --json/--stats with -o are not
# pinned here (timing fields; prg currently rejects
# --json -o outright where rg accepts it).
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_only.sh
#   sh scripts/verify_only.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# RIPGREP_CONFIG_PATH is unset so a caller's config cannot
# change what is measured. Exit 0 = all passed, 1 = any failed
# or binary missing, 2 = usage error. Last line is always:
#   VERIFY ONLY <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_only.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_only: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_only.sh [PRG]" >&2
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
            echo "FAIL verify_only: PRG binary not executable: $PRG" >&2
            echo "VERIFY ONLY 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_only: PRG binary not found: $PRG" >&2
            echo "VERIFY ONLY 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-only.XXXXXX") || {
    echo "FAIL verify_only: cannot create temp dir" >&2
    echo "VERIFY ONLY 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_only: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY ONLY 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# a.txt: 36 bytes; matches line 1 col 4 (off 3) and col 14
# (off 13), line 3 col 1 (off 29); line 2 starts at 23.
printf 'xx needle yy needle zz\nplain\nneedle\n' >"$tmp/a.txt"
printf 'ab12cd345ef\nno digits\nx9y\n' >"$tmp/n.txt"
printf '\taa needle\n' >"$tmp/tab.txt"
# u.txt: caf + U+00E9 (2 bytes) + space,
# needle at byte 6 (col 7); line 2 three 3-byte Bangla chars
# + space, needle at byte 10 of line (col 11), line off 13.
printf 'caf\303\251 needle\n\340\246\254\340\246\276\340\246\202 needle\n' >"$tmp/u.txt"
printf 'aaaa\nbaa\n' >"$tmp/rep.txt"
printf 'abc\ndef\n' >"$tmp/e.txt"
printf 'needle needle' >"$tmp/nonl.txt"
printf 'xneedle\n' >"$tmp/b.txt"
printf 'needle_ _needle needle.\n' >"$tmp/w.txt"
printf 'NEEDLE Needle needle\n' >"$tmp/case.txt"
printf 'one two one\n' >"$tmp/alt.txt"
printf 'aa needle\r\nbb needle\r\n' >"$tmp/crlf.txt"
: >"$tmp/empty.txt"
# big.txt: 600000 "x\n" lines (1.2MB, past the 1MiB mmap
# threshold) then needle at line 600001, byte offset 1200000.
awk 'BEGIN { for (i = 0; i < 600000; i++) print "x"; print "needle" }' \
    >"$tmp/big.txt"
# long.txt: 10000 x then needle at col 10001, offset 10000.
awk 'BEGIN { s = ""; for (i = 0; i < 10000; i++) s = s "x";
             print s "needle" }' >"$tmp/long.txt"
for f in a.txt n.txt tab.txt u.txt rep.txt e.txt nonl.txt b.txt \
         w.txt case.txt alt.txt crlf.txt big.txt long.txt; do
    if [ ! -s "$tmp/$f" ]; then
        echo "FAIL verify_only: corpus fixture missing/empty: $f" >&2
        echo "VERIFY ONLY 0/1"
        exit 1
    fi
done
cd "$tmp" || {
    echo "FAIL verify_only: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY ONLY 0/1"
    exit 1
}

pass=0
fail=0

# check <name> <want-exit> <expected> <args...>
# Expected stdout uses \n escapes; compared byte-exact,
# stderr must be empty.
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] \
        && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_only/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_only/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat -v "$tmp/exp"
        echo "--- actual stdout ---"; cat -v "$tmp/out"
        echo "--- actual stderr ---"; cat -v "$tmp/err"
        fail=$((fail + 1))
    fi
}

# check_err <name> <args...>: exit 2, empty stdout,
# non-empty stderr (wording is free).
check_err() {
    _name=$1; shift
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        echo "PASS verify_only/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_only/$_name: exit $_code (want 2)"
        echo "--- actual stdout ---"; cat -v "$tmp/out"
        echo "--- actual stderr ---"; cat -v "$tmp/err"
        fail=$((fail + 1))
    fi
}

E_LINE='a.txt:1:4:0:xx needle yy needle zz\na.txt:3:1:29:needle\n'
E_ONLY='a.txt:1:4:3:needle\na.txt:1:14:13:needle\na.txt:3:1:29:needle\n'

# --- field order / coordinate bases --------------------------------
check line_col_off        0 "$E_LINE" -H -n --column -b needle a.txt
check col_off_order_swapped 0 "$E_LINE" -H --byte-offset --column -n needle a.txt
check column_implies_line 0 'a.txt:1:4:xx needle yy needle zz\na.txt:3:1:needle\n' -H --column needle a.txt
check byteoff_no_line     0 'a.txt:0:xx needle yy needle zz\na.txt:29:needle\n' -H -b needle a.txt
check col_off_implies_line 0 'a.txt:1:4:0:xx needle yy needle zz\na.txt:3:1:29:needle\n' -H --column -b needle a.txt
check no_line_after_column 0 'a.txt:4:xx needle yy needle zz\na.txt:1:needle\n' -H -n --column --no-line-number needle a.txt
check no_line_before_column 0 'a.txt:4:xx needle yy needle zz\na.txt:1:needle\n' -H --no-line-number --column needle a.txt
check short_no_line       0 'a.txt:4:xx needle yy needle zz\na.txt:1:needle\n' -H --column -N needle a.txt
check no_filename_fields  0 '1:4:xx needle yy needle zz\n3:1:needle\n' -H -n --column -I needle a.txt
check multifile_offsets_reset 0 'a.txt:1:4:0:xx needle yy needle zz\na.txt:3:1:29:needle\nb.txt:1:2:0:xneedle\n' -H -n --column -b needle a.txt b.txt
check same_file_twice     0 "$E_LINE$E_LINE" -H -n --column -b needle a.txt a.txt

# --- only-matching rows ---------------------------------------------
check only_col_off        0 "$E_ONLY" -H -n --column -b -o needle a.txt
check only_long_forms     0 "$E_ONLY" -H --only-matching --column --byte-offset needle a.txt
check only_column_implies_line 0 'a.txt:1:4:needle\na.txt:1:14:needle\na.txt:3:1:needle\n' -H -o --column needle a.txt
check only_byteoff_match_start 0 'a.txt:3:needle\na.txt:13:needle\na.txt:29:needle\n' -H -o -b needle a.txt
check only_bundled_ob     0 'a.txt:3:needle\na.txt:13:needle\na.txt:29:needle\n' -H -ob needle a.txt
check only_bundled_no     0 'a.txt:1:needle\na.txt:1:needle\na.txt:3:needle\n' -H -no needle a.txt
check only_no_filename    0 '1:4:3:needle\n1:14:13:needle\n3:1:29:needle\n' -I -n --column -b -o needle a.txt
check only_digits_columns 0 'n.txt:1:3:12\nn.txt:1:7:345\nn.txt:3:2:9\n' -H -n --column -o '[0-9]+' n.txt
check only_no_trailing_nl 0 'nonl.txt:1:1:0:needle\nnonl.txt:1:8:7:needle\n' -H -n --column -b -o needle nonl.txt
check only_crlf_offsets   0 'crlf.txt:1:4:3:needle\ncrlf.txt:2:4:14:needle\n' -H -n --column -b -o needle crlf.txt
check only_alternation_order 0 'alt.txt:one\nalt.txt:two\nalt.txt:one\n' -H -o 'one|two' alt.txt
check column_first_match_wins 0 'alt.txt:1:1:one two one\n' -H -n --column 'two|one' alt.txt
check column_multi_pattern 0 'a.txt:1:4:xx needle yy needle zz\na.txt:2:1:plain\na.txt:3:1:needle\n' -H -n --column -e plain -e needle a.txt
check only_multi_pattern  0 'a.txt:needle\na.txt:needle\na.txt:plain\na.txt:needle\n' -H -o -e plain -e needle a.txt
check only_adjacent_nonoverlap 0 'rep.txt:aa\nrep.txt:aa\nrep.txt:aa\n' -H -o 'aa' rep.txt
check only_greedy         0 'rep.txt:aaaa\nrep.txt:aa\n' -H -o 'a+' rep.txt

# --- column is bytes: tab / UTF-8 / long line / big file -----------
check column_tab_counts_one 0 'tab.txt:1:5:0:\taa needle\n' -H -n --column -b needle tab.txt
check column_utf8_bytes   0 'u.txt:1:7:0:caf\303\251 needle\nu.txt:2:11:13:\340\246\254\340\246\276\340\246\202 needle\n' -H -n --column -b needle u.txt
check only_utf8_byteoff   0 'u.txt:1:7:6:needle\nu.txt:2:11:23:needle\n' -H -n --column -b -o needle u.txt
check column_long_line    0 'long.txt:1:10001:0:'"$(awk 'BEGIN { s=""; for (i=0;i<10000;i++) s=s "x"; printf "%s", s }')"'needle\n' -H -n --column -b needle long.txt
check only_long_line_off  0 'long.txt:1:10001:10000:needle\n' -H -n --column -b -o needle long.txt
check byteoff_big_file    0 'big.txt:600001:1:1200000:needle\n' -H -n --column -b needle big.txt
check only_big_file_off   0 'big.txt:600001:1:1200000:needle\n' -H -n --column -b -o needle big.txt

# --- empty matches / anchors -----------------------------------------
check only_empty_every_pos 0 'e.txt:1:1:\ne.txt:1:2:\ne.txt:1:3:\ne.txt:1:4:\ne.txt:2:1:\ne.txt:2:2:\ne.txt:2:3:\ne.txt:2:4:\n' -H -n --column -o 'x*' e.txt
check only_empty_suppressed_after_match 0 'rep.txt:1:1:aaaa\nrep.txt:2:1:\nrep.txt:2:2:aa\n' -H -n --column -o 'a*' rep.txt
check column_dollar_eol   0 'e.txt:1:4:abc\ne.txt:2:4:def\n' -H -n --column '$' e.txt
check only_caret_empty    0 '\n\n\n' -o '^' a.txt
check column_caret        0 'a.txt:1:1:xx needle yy needle zz\na.txt:2:1:plain\na.txt:3:1:needle\n' -H -n --column '^' a.txt

# --- pattern modes ----------------------------------------------------
check only_word_bounds    0 'w.txt:needle\n' -H -o -w needle w.txt
check column_word_bounds  0 'w.txt:1:17:needle_ _needle needle.\n' -H -n --column -w needle w.txt
check column_boundary_re  0 'w.txt:1:17:needle_ _needle needle.\n' -H -n --column '\bneedle\b' w.txt
check only_ignore_case_preserves 0 'case.txt:NEEDLE\ncase.txt:Needle\ncase.txt:needle\n' -H -o -i needle case.txt
check column_smart_case   0 'case.txt:1:1:NEEDLE Needle needle\n' -H -n --column -S needle case.txt
check column_fixed_string 0 'a.txt:1:4:xx needle yy needle zz\n' -H -n --column -F 'needle yy' a.txt
check column_line_regexp  0 'a.txt:3:1:needle\n' -H -n --column -x needle a.txt

# --- context / invert rows: byte-offset yes, column no --------------
check context_byteoff_no_column 0 'a.txt:1:4:0:xx needle yy needle zz\na.txt-2-23-plain\na.txt:3:1:29:needle\n' -H -n -C1 --column -b needle a.txt
check invert_no_column    0 'a.txt:2:plain\n' -H -n -v --column needle a.txt
check invert_byteoff      0 'a.txt:2:23:plain\n' -H -n -v --column -b needle a.txt
check invert_only_whole_line 0 'a.txt:2:23:plain\n' -H -n -v -o --column -b needle a.txt

# --- mode precedence: count/files beat -o, ignore coordinates -------
check count_ignores_column 0 'a.txt:2\n' -H -c --column -b needle a.txt
check count_matches_ignores 0 'a.txt:3\n' -H --count-matches --column -b needle a.txt
check files_ignores_column 0 'a.txt\n' -H -l --column -b needle a.txt
check count_then_only_counts_occ 0 'a.txt:3\n' -H -c -o needle a.txt
check only_then_count_counts_occ 0 'a.txt:3\n' -H -o -c needle a.txt
check count_matches_then_only 0 'a.txt:3\n' -H --count-matches -o needle a.txt
check only_then_count_matches 0 'a.txt:3\n' -H -o --count-matches needle a.txt
check files_then_only     0 'a.txt\n' -H -l -o needle a.txt
check only_then_files     0 'a.txt\n' -H -o -l needle a.txt
check files_without_then_only 1 '' -H --files-without-match -o needle a.txt
check only_then_files_without 1 '' -H -o --files-without-match needle a.txt

# --- max-count / quiet / no-match ------------------------------------
check maxcount_only_all_occ_on_line 0 'a.txt:needle\na.txt:needle\n' -H -o -m1 needle a.txt
check maxcount_column     0 'a.txt:1:4:xx needle yy needle zz\n' -H -n --column -m1 needle a.txt
check maxcount_zero_column 1 '' -H -n --column -m0 needle a.txt
check maxcount_zero_only  1 '' -H -o -m0 needle a.txt
check quiet_only_match    0 '' -q -o needle a.txt
check quiet_column_nomatch 1 '' -q --column zzzqqq a.txt
check only_nomatch        1 '' -H -o zzzqqq a.txt
check column_nomatch      1 '' -H --column zzzqqq a.txt
check only_empty_file     1 '' -H -o needle empty.txt

# --- undo flags: last wins, re-enable --------------------------------
check no_column_undoes    0 'a.txt:xx needle yy needle zz\na.txt:needle\n' -H --column --no-column needle a.txt
check no_column_then_column 0 'a.txt:1:4:xx needle yy needle zz\na.txt:3:1:needle\n' -H --column --no-column --column needle a.txt
check no_byteoff_undoes   0 'a.txt:xx needle yy needle zz\na.txt:needle\n' -H -b --no-byte-offset needle a.txt
check no_byteoff_then_b   0 'a.txt:0:xx needle yy needle zz\na.txt:29:needle\n' -H -b --no-byte-offset -b needle a.txt
check only_no_column_then_column 0 'a.txt:1:4:needle\na.txt:1:14:needle\na.txt:3:1:needle\n' -H -o --no-column --column needle a.txt

# --- trim / max-columns / null ----------------------------------------
check trim_keeps_coords    0 'tab.txt:1:5:0:aa needle\n' -H --trim -n --column -b needle tab.txt
check max_columns_line    0 'a.txt:1:4:[Omitted long line with 2 matches]\na.txt:3:1:[Omitted long line with 1 matches]\n' -H -n --column --max-columns 5 needle a.txt
check max_columns_only    0 '[Omitted long matching line]\n[Omitted long matching line]\n[Omitted long matching line]\n' -o --max-columns 3 needle a.txt
check null_path_prefix    0 'a.txt\000needle\na.txt\000needle\na.txt\000needle\n' -H --null -o needle a.txt
check null_only_no_path   0 'needle\nneedle\nneedle\n' --null -o needle a.txt

# --- invalid forms -----------------------------------------------------
check_err err_column_value --column=z needle a.txt
check_err err_only_value   -o=z needle a.txt
check_err err_only_long_value --only-matching=x needle a.txt
check_err err_no_only_matching -o --no-only-matching needle a.txt
check_err err_byteoff_value --byte-offset=1 needle a.txt

total=$((pass + fail))
echo "VERIFY ONLY $pass/$total"
[ "$fail" -eq 0 ]
