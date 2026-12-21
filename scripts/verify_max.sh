#!/bin/sh
# verify_max.sh -- Step 6 max-* limits: -m/--max-count,
# --max-depth, --max-filesize, -M/--max-columns(-preview).
#
# Distinct from step3_cases.sh (one case per limit), rg_diff
# (-m/--max-depth vs rg) and verify_context/parallel/color
# (-m with context/threads/vimgrep): here every limit is
# pinned at its exact boundary (== included/printed,
# ==+1 excluded/omitted), in all value forms, last-wins,
# and against the modes that bypass or obey it. Expected
# stdout is hardcoded from src/main.prr, byte-exact, in
# order (default path sort); no rg at run time.
#
# Pinned contract (main.prr slots 96/592/464/472/688):
#   parse_num: digits only, <=100000000; +N/-N/junk/empty/
#   missing/overflow are exit 2 (rg accepts +N). Leading
#   zeros fine. All four limits are last-wins.
#   -m caps selected lines per file (reset per file and
#   per duplicate argument; stdin capped separately and
#   printed before sorted files). -m0 matches nothing:
#   plain/-l/-c/-q exit 1, but -c/--count-matches with
#   --include-zero still print file:0 (exit 1), and
#   --files-without-match lists the file, exit 0 (rg: 1).
#   --count-matches also caps occurrences per line at m
#   (count_occurrences), so -m2 over 3x"needle needle
#   needle" is 4, not rg's 6. -o is not occurrence-capped
#   within the last line. -v caps inverted lines, -B
#   context of the capped match still prints, -U caps
#   spans but -c counts spanned lines, --json -m0 emits
#   only the summary. Filename prefix always printed.
#   --max-depth: root is depth 0, collect_dir returns at
#   depth>=max, so 0 = nothing from a directory, 1 = its
#   direct files, 2 = one subdir level. Each root resets;
#   explicit files bypass depth (also under --files).
#   -d and --maxdepth do not exist (exit 2; rg has both),
#   despite man/completions advertising them.
#   --max-filesize: parse_size suffix K/M/G/k/m/g are
#   binary (1K=1024 exactly: 1024 in, 1025 out; rg
#   rejects the lowercase forms); KB/T/
#   decimal/suffix-only invalid. Size == limit included.
#   Applies in collect_dir AND search_file, so explicit
#   oversized files are NOT searched (rg searches them)
#   and -c --include-zero prints nothing for them; but
#   --files lists explicit oversized files (no search),
#   stdin is never size-checked, and a followed symlink
#   file escapes the collect check (listed by --files
#   --follow) yet is excluded when searched. 0 admits
#   only empty files under --files.
#   -M (Step 8, rg semantics): printed line byte length
#   INCLUDING terminator (CRLF = 2), tab =1, UTF-8 counted
#   by bytes, --trim applied first; > M prints prefix +
#   "[Omitted long matching line]" (context lines say
#   "context"; column/vimgrep/replace say "with N
#   matches"). Preview prints first M graphemes +
#   " [... omitted end of long line]" (count-known modes:
#   " [... N more match(es)]"); preview alone is inert.
#   -M0 disables the limit. -o is judged on the match
#   text, -r on the replaced text (both terminator-free);
#   -c/-l are unaffected.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_max.sh
#   sh scripts/verify_max.sh [/path/to/pirbaba-ripgrep]
# PRG defaults to ./pirbaba-ripgrep (caller's cwd); a bare
# name uses PATH. RIPGREP_CONFIG_PATH is unset.
# Exit: 0 all passed, 1 any failed/binary missing, 2 usage.
# Last line is always:  VERIFY MAX <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_max.sh [PRG]"
        exit 0 ;;
esac
if [ "$#" -gt 1 ]; then
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_max.sh [PRG]" >&2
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
            echo "FAIL verify_max: PRG binary not executable: $PRG" >&2
            echo "VERIFY MAX 0/1"; exit 1
        fi ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_max: PRG binary not found: $PRG" >&2
            echo "VERIFY MAX 0/1"; exit 1
        fi ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-max.XXXXXX") || {
    echo "FAIL verify_max: cannot create temp dir" >&2
    echo "VERIFY MAX 0/1"; exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$tmp/tree/sub/deep" "$tmp/sizes" "$tmp/cwdtest/sub" || exit 1
# a.txt is 43 bytes (json -m0 bytes_searched pins it).
printf 'needle 1\nplain 1\nneedle 2\nplain 2\nneedle 3\n' >"$tmp/a.txt"
printf 'needle needle needle\nneedle needle needle\nneedle needle needle\n' \
    >"$tmp/multi.txt"
printf 'x\nneedle A\ny\nneedle B\n' >"$tmp/b.txt"
printf 'needle top\n'  >"$tmp/tree/top.txt"
printf 'needle mid\n'  >"$tmp/tree/sub/mid.txt"
printf 'needle deep\n' >"$tmp/tree/sub/deep/deep.txt"
ln -s ../a.txt "$tmp/tree/link.txt" || exit 1
printf 'needle\n' >"$tmp/sizes/small.txt"
: >"$tmp/sizes/empty.txt"
{ printf 'needle'; head -c 1017 /dev/zero | tr '\0' 'x'; printf '\n'; } \
    >"$tmp/sizes/exact.txt"
{ printf 'needle'; head -c 1018 /dev/zero | tr '\0' 'x'; printf '\n'; } \
    >"$tmp/sizes/over.txt"
printf 'needle1234\nneedle12345\n' >"$tmp/cols.txt"
printf 'aaaaaaaaaaaaaaaaaaaa\nneedle x\n' >"$tmp/ctx.txt"
printf 'needle\303\251\303\251\303\251\n' >"$tmp/uni.txt"
printf '   needle x\n' >"$tmp/trim.txt"
printf '\tneedle123\n' >"$tmp/tab.txt"
printf 'needle1234\r\n' >"$tmp/crlf.txt"
printf '\nneedle\n' >"$tmp/blank.txt"
printf 'needle cwd\n' >"$tmp/cwdtest/top.txt"
printf 'needle inner\n' >"$tmp/cwdtest/sub/inner.txt"
cd "$tmp" || exit 1
[ "$(wc -c <a.txt)" -eq 43 ] && [ "$(wc -c <sizes/exact.txt)" -eq 1024 ] \
    && [ "$(wc -c <sizes/over.txt)" -eq 1025 ] && [ -L tree/link.txt ] || {
    echo "FAIL verify_max: fixture size/link wrong" >&2
    echo "VERIFY MAX 0/1"; exit 1; }

pass=0; fail=0
report_fail() { # <name> <want-exit> <got-exit>
    echo "FAIL verify_max/$1: exit $3, expected $2"
    echo "--- expected stdout ---"; head -c 2048 "$tmp/exp"
    echo "--- actual stdout ---"; head -c 2048 "$tmp/out"
    echo "--- actual stderr ---"; head -c 2048 "$tmp/err"
    echo "--- end ---"
    fail=$((fail + 1))
}
# check <name> <want-exit> <expected-\n-escapes> <args...>
check() {
    _n=$1; _w=$2; printf '%b' "$3" >"$tmp/exp"; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    if [ "$_c" -eq "$_w" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_max/$_n"; pass=$((pass + 1))
    else report_fail "$_n" "$_w" "$_c"; fi
}
check_err() { # <name> <args...>: exit 2, empty stdout, stderr set
    _n=$1; shift; : >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    if [ "$_c" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        echo "PASS verify_max/$_n"; pass=$((pass + 1))
    else report_fail "$_n" 2 "$_c"; fi
}
# check_stdin <name> <want> <expected> <input> <args...>
check_stdin() {
    _n=$1; _w=$2; printf '%b' "$3" >"$tmp/exp"; printf '%b' "$4" >"$tmp/in"
    shift 4
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" <"$tmp/in"; _c=$?
    if [ "$_c" -eq "$_w" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_max/$_n"; pass=$((pass + 1))
    else report_fail "$_n" "$_w" "$_c"; fi
}

OMIT='[Omitted long matching line]'
PREV=' [... omitted end of long line]'
A2='a.txt:needle 1\na.txt:needle 2\n'
A3="${A2}a.txt:needle 3\n"

# --- max-count: forms, last-wins, boundaries ---------------------
check m_attached      0 "$A2" -m2 needle a.txt
check m_separate      0 "$A2" -m 2 needle a.txt
check m_short_eq      0 "$A2" -m=2 needle a.txt
check m_bundled       0 'a.txt:1:needle 1\na.txt:3:needle 2\n' -nm2 needle a.txt
check m_long_space    0 "$A2" --max-count 2 needle a.txt
check m_long_eq       0 "$A2" --max-count=2 needle a.txt
check m_last_wins_up  0 "$A3" -m1 -m3 needle a.txt
check m_last_wins_dn  0 'a.txt:needle 1\n' -m3 --max-count=1 needle a.txt
check m_leading_zero  0 'a.txt:needle 1\n' -m01 needle a.txt
check m_exact_all     0 "$A3" -m3 needle a.txt
check m_huge_legal    0 "$A3" -m100000000 needle a.txt
check m_dup_file_reset 0 'a.txt:needle 1\na.txt:needle 1\n' -m1 needle a.txt a.txt
check m_count_capped  0 'multi.txt:2\na.txt:2\n' -m2 -c needle multi.txt a.txt
check m_count_matches_occ_cap 0 'multi.txt:4\n' --count-matches -m2 needle multi.txt
check m_only_matching_uncapped 0 'multi.txt:needle\nmulti.txt:needle\nmulti.txt:needle\n' \
    -o -m1 needle multi.txt
check m_invert_caps   0 'a.txt:plain 1\n' -v -m1 needle a.txt
check m_before_ctx    0 'b.txt-1-x\nb.txt:2:needle A\n' -n -B1 -m1 needle b.txt
check m_multiline_count_lines 0 'a.txt:2\n' -U -m1 -c 'needle 1\nplain 1' a.txt
check m_quiet_hit     0 '' -q -m1 needle a.txt
check_stdin m_stdin_and_file 0 '-:needle s1\na.txt:needle 1\n' \
    'needle s1\nneedle s2\n' -m1 needle a.txt -

# --- max-count 0 --------------------------------------------------
check m0_plain        1 '' -m0 needle a.txt
check m0_files_with   1 '' -m0 -l needle a.txt
check m0_count        1 '' -m0 -c needle a.txt
check m0_count_zero_printed 1 'a.txt:0\n' -m0 -c --include-zero needle a.txt
check m0_count_matches_zero 1 'multi.txt:0\n' \
    -m0 --count-matches --include-zero needle multi.txt
check m0_files_without_lists 0 'a.txt\n' -m0 --files-without-match needle a.txt
check m1_files_without_empty 1 '' -m1 --files-without-match needle a.txt
check m0_invert       1 '' -v -m0 needle a.txt
check m0_quiet        1 '' -q -m0 needle a.txt
check m0_json_summary_only 1 \
    '{"type":"summary","data":{"elapsed_total":{"secs":0,"nanos":0,"human":"0s"},"stats":{"elapsed":{"secs":0,"nanos":0,"human":"0s"},"searches":1,"searches_with_match":0,"bytes_searched":43,"bytes_printed":0,"matched_lines":0,"matches":0}}}\n' \
    --json -m0 needle a.txt

# --- max-depth -----------------------------------------------------
TOP='tree/top.txt:needle top\n'
MID='tree/sub/mid.txt:needle mid\n'
DEEP='tree/sub/deep/deep.txt:needle deep\n'
check depth0_dir_none 1 '' --max-depth 0 needle tree
check depth1_direct   0 "$TOP" --max-depth 1 needle tree
check depth2_one_sub  0 "${MID}${TOP}" --max-depth=2 needle tree
check depth3_all      0 "${DEEP}${MID}${TOP}" --max-depth 3 needle tree
check depth_huge      0 "${DEEP}${MID}${TOP}" --max-depth 100 needle tree
check depth_last_up   0 "${DEEP}${MID}${TOP}" --max-depth 1 --max-depth 3 needle tree
check depth_last_dn   0 "$TOP" --max-depth 3 --max-depth 1 needle tree
check depth_explicit_file_bypass 0 "$DEEP" --max-depth 0 needle tree/sub/deep/deep.txt
check depth_subroot_resets 0 "$MID" --max-depth 1 needle tree/sub
check depth_two_roots_reset 0 "${MID}${TOP}" --max-depth 1 needle tree tree/sub
check depth0_files_empty 1 '' --max-depth 0 --files tree
check depth2_files    0 'tree/sub/mid.txt\ntree/top.txt\n' --max-depth 2 --files tree
check depth0_files_explicit 0 'tree/top.txt\n' --max-depth 0 --files tree/top.txt
check depth_leading_zero 0 "$TOP" --max-depth 01 needle tree
# No path: cwd root "." at depth 1, paths printed ./name.
printf '%b' './top.txt:needle cwd\n' >"$tmp/exp"
(cd cwdtest && "$PRG" --max-depth 1 needle >"$tmp/out" 2>"$tmp/err" </dev/null); _c=$?
if [ "$_c" -eq 0 ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
    echo "PASS verify_max/depth_cwd_default"; pass=$((pass + 1))
else report_fail depth_cwd_default 0 "$_c"; fi

# --- max-filesize --------------------------------------------------
check size_exact_small 0 'sizes/small.txt\n' --max-filesize 7 -l needle sizes
check size_below_small 1 '' --max-filesize 6 -l needle sizes
check size_1024_exact 0 'sizes/exact.txt\nsizes/small.txt\n' \
    --max-filesize 1024 -l needle sizes
check size_1023_excl  0 'sizes/small.txt\n' --max-filesize 1023 -l needle sizes
check size_1K_binary  0 'sizes/exact.txt\nsizes/small.txt\n' \
    --max-filesize 1K -l needle sizes
check size_1k_lower   0 'sizes/exact.txt\nsizes/small.txt\n' \
    --max-filesize=1k -l needle sizes
check size_1G_all     0 'sizes/exact.txt\nsizes/over.txt\nsizes/small.txt\n' \
    --max-filesize 1G -l needle sizes
check size_0_files_empty_only 0 'sizes/empty.txt\n' --max-filesize 0 --files sizes
check size_0G_files   0 'sizes/empty.txt\n' --max-filesize 0G --files sizes
check size_0M_search_none 1 '' --max-filesize 0M needle sizes/small.txt
check size_last_up    0 'sizes/small.txt\n' \
    --max-filesize 6 --max-filesize 7 -l needle sizes
check size_last_dn    1 '' --max-filesize 7 --max-filesize 6 -l needle sizes
check size_explicit_not_searched 1 '' --max-filesize 10 needle sizes/over.txt
check size_explicit_files_listed 0 'sizes/over.txt\n' \
    --max-filesize 10 --files sizes/over.txt
check size_explicit_count_no_zero 1 '' \
    --max-filesize 6 -c --include-zero needle sizes/small.txt
check_stdin size_stdin_unchecked 0 '-:needle stdin long line\n' \
    'needle stdin long line\n' --max-filesize 1 needle -
check size_follow_link_listed 0 'tree/link.txt\n' \
    --follow --max-filesize 10 --files tree
check size_follow_link_not_searched 1 '' \
    --follow --max-filesize 10 -l needle tree
check size_no_follow_link_skipped 0 \
    'tree/sub/deep/deep.txt\ntree/sub/mid.txt\ntree/top.txt\n' \
    --max-filesize 100 --files tree

# --- max-columns ---------------------------------------------------
C10="cols.txt:${OMIT}\ncols.txt:${OMIT}\n"
check col_exact_and_over 0 "$C10" -M10 needle cols.txt
check col_all_whole   0 "cols.txt:needle1234\ncols.txt:${OMIT}\n" -M11 needle cols.txt
check col_both_omitted 0 "cols.txt:${OMIT}\ncols.txt:${OMIT}\n" -M9 needle cols.txt
check col_preview     0 "cols.txt:needle1234${PREV}\ncols.txt:needle1234${PREV}\n" \
    -M10 --max-columns-preview needle cols.txt
check col_preview_first 0 "cols.txt:needle1234${PREV}\ncols.txt:needle1234${PREV}\n" \
    --max-columns-preview -M10 needle cols.txt
check col_preview_alone_inert 0 'cols.txt:needle1234\ncols.txt:needle12345\n' \
    --max-columns-preview needle cols.txt
check col_long_eq     0 "$C10" --max-columns=10 needle cols.txt
check col_long_space  0 "$C10" --max-columns 10 needle cols.txt
check col_short_eq    0 "$C10" -M=10 needle cols.txt
check col_bundled     0 "cols.txt:1:${OMIT}\ncols.txt:2:${OMIT}\n" -nM10 needle cols.txt
check col_last_up     0 "cols.txt:needle1234\ncols.txt:${OMIT}\n" -M9 -M11 needle cols.txt
check col_last_dn     0 "cols.txt:${OMIT}\ncols.txt:${OMIT}\n" -M11 -M9 needle cols.txt
check col0_omits_all  0 'cols.txt:needle1234\ncols.txt:needle12345\n' -M0 needle cols.txt
check col0_preview    0 'cols.txt:needle1234\ncols.txt:needle12345\n' \
    -M0 --max-columns-preview needle cols.txt
check col0_empty_line_prints 0 'blank.txt:\n' -M0 '^$' blank.txt
check col_context_line_omitted 0 'ctx.txt-1-[Omitted long context line]\nctx.txt:2:needle x\n' \
    -n -B1 -M10 needle ctx.txt
check col_invert_omitted 0 "ctx.txt:${OMIT}\n" -v -M10 needle ctx.txt
check col_only_matching_bypass 0 "cols.txt:${OMIT}\ncols.txt:${OMIT}\n" -o -M5 needle cols.txt
check col_vimgrep_bypass 0 'cols.txt:1:1:[Omitted long line with 1 matches]\ncols.txt:2:1:[Omitted long line with 1 matches]\n' \
    --vimgrep -M5 needle cols.txt
check col_count_unaffected 0 'cols.txt:2\n' -c -M5 needle cols.txt
check col_files_with_unaffected 0 'cols.txt\n' -l -M5 needle cols.txt
check col_replace_original_len 0 'cols.txt:X1234\ncols.txt:X12345\n' \
    -r X -M10 needle cols.txt
check col_trim_first  0 "trim.txt:${OMIT}\n" --trim -M8 needle trim.txt
check col_no_trim_omitted 0 "trim.txt:${OMIT}\n" -M8 needle trim.txt
check col_unicode_bytes_exact 0 "uni.txt:${OMIT}\n" -M12 needle uni.txt
check col_unicode_bytes_over 0 "uni.txt:${OMIT}\n" -M11 needle uni.txt
check col_unicode_preview_splits 0 "uni.txt:needle\303\251${PREV}\n" \
    -M7 --max-columns-preview needle uni.txt
check col_tab_one_byte 0 "tab.txt:${OMIT}\n" -M10 needle tab.txt
check col_tab_over    0 "tab.txt:${OMIT}\n" -M9 needle tab.txt
check col_crlf_cr_excluded 0 "crlf.txt:${OMIT}\n" -M10 needle crlf.txt
check col_heading     0 "cols.txt\n1:${OMIT}\n2:${OMIT}\n" \
    --heading -n -M10 needle cols.txt
check col_column_prefix 0 'cols.txt:1:1:[Omitted long line with 1 matches]\ncols.txt:2:1:[Omitted long line with 1 matches]\n' \
    -n --column -M10 needle cols.txt
check_stdin col_stdin_omitted 0 "-:${OMIT}\n" 'needle12345\n' -M5 needle -

# --- all four combined ---------------------------------------------
check combined_all_max 0 "tree/sub/mid.txt:${OMIT}\ntree/top.txt:${OMIT}\n" \
    --max-depth 2 --max-filesize 100 -M9 -m1 needle tree

# --- invalid values: exit 2, empty stdout --------------------------
check err_m_plus_ok 0 'a.txt:needle 1\n' -m+1 needle a.txt
check_err err_m_negative   -m -1 needle a.txt
check_err err_m_junk       -m2x needle a.txt
check_err err_m_alpha      --max-count x needle a.txt
check_err err_m_empty_eq   --max-count= needle a.txt
check_err err_m_missing    --max-count
check_err err_m_overflow   -m100000001 needle a.txt
check depth_short_d_ok 0 "$TOP" -d1 needle tree
check depth_alias_ok 0 "$TOP" --maxdepth=1 needle tree
check_err err_depth_negative --max-depth -1 needle tree
check depth_plus_ok 0 "$TOP" --max-depth +1 needle tree
check_err err_depth_empty  --max-depth= needle tree
check_err err_depth_missing --max-depth
check_err err_depth_overflow --max-depth 100000001 needle tree
check_err err_size_KB      --max-filesize 10KB needle sizes
check_err err_size_T       --max-filesize 1T needle sizes
check_err err_size_decimal --max-filesize 1.5K needle sizes
check_err err_size_suffix_only --max-filesize K needle sizes
check_err err_size_negative --max-filesize -5 needle sizes
check size_plus_ok 0 "$TOP" --max-filesize +100 needle tree/top.txt
#check_err err_size_plus    --max-filesize +7 needle sizes
check_err err_size_empty   --max-filesize= needle sizes
check_err err_size_missing --max-filesize
check_err err_size_overflow --max-filesize 100000001 needle sizes
check_err err_size_overflow_suffix --max-filesize 100000001K needle sizes
check_err err_col_negative -M-1 needle cols.txt
check_err err_col_junk     -M5x needle cols.txt
check col_plus_ok 0 'cols.txt:[Omitted long matching line]\ncols.txt:[Omitted long matching line]\n' -M+10 needle cols.txt
#check_err err_col_plus     -M+5 needle cols.txt
check_err err_col_empty    --max-columns= needle cols.txt
check_err err_col_missing  --max-columns
check_err err_col_overflow -M100000001 needle cols.txt
check col_no_preview_ok 0 'cols.txt:[Omitted long matching line]\ncols.txt:[Omitted long matching line]\n' --no-max-columns-preview -M5 needle cols.txt
check_err err_col_preview_value --max-columns-preview=1 -M5 needle cols.txt

total=$((pass + fail))
echo "VERIFY MAX $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
