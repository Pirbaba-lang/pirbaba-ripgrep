#!/bin/sh
# verify_stats.sh -- Step 6 --stats verification: the four
# counters and exactly which searches feed them. Distinct
# from verify_stdin.sh (one stdin stats case), verify_parallel.sh
# (stats line count at -jN, never the numbers) and the JSON
# scripts (summary object shape): here every expected stdout
# is byte-exact, so the stats block's wording, order, position
# and numbers are all pinned together with the match output.
#
# Pinned contract (src/main.prr stats_print + counters
# 712/720/728/736):
#   Block is exactly, appended after all match output with
#   no blank separator and no elapsed/bytes-printed lines
#   (rg prints both; this binary does not):
#     <matches> matches / <lines> matched lines /
#     <files> files searched / <bytes> bytes searched
#   matches = occurrences on counted lines (not lines);
#   matched lines = selected lines, so -v counts inverted
#   lines with 0 matches, context lines never count, and
#   --files-without-match still reports the matched totals.
#   -m caps matches+lines per file; files+bytes are always
#   the whole searched buffers. Files/bytes count only
#   buffers actually searched: hidden, glob-excluded,
#   max-filesize-excluded and (in recursion) binary files
#   contribute nothing; empty files count 1 file/0 bytes;
#   duplicates and stdin count per search; a missing path
#   adds nothing but stats still print (exit 2); --files
#   prints no stats at all. --stats repeats idempotently;
#   --no-stats wired Step 8; --stats=1 usage error (exit 2).
#   --json --stats prints the JSON summary first, then the
#   plain block, with agreeing numbers.
#
# Quirks pinned as-is (fix = update this script):
#   -q plain search returns at the first selected line
#   before the files/bytes/lines totals are added, so
#   --stats -q reports that line's occurrences but
#   0 matched lines / 0 files / 0 bytes. -q with no match
#   searches everything and reports full files/bytes.
#   --json and -U have no such early return: -q there
#   reports full totals.
#   A >=16MiB plain search takes the streaming path
#   (search_stream_fd), which never adds occurrences:
#   matches reads 0 while lines/files/bytes are correct.
#   -c disables streaming, so the same file then reports
#   its real match count. The 1MiB..16MiB mmap path
#   counts normally.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_stats.sh
#   sh scripts/verify_stats.sh [/path/to/pirbaba-ripgrep]
# PRG defaults to ./pirbaba-ripgrep (caller's cwd); a bare
# name uses PATH. RIPGREP_CONFIG_PATH is unset.
# Exit: 0 all passed, 1 any failed/binary missing, 2 usage.
# Last line is always:  VERIFY STATS <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_stats.sh [PRG]"
        exit 0 ;;
esac
if [ "$#" -gt 1 ]; then
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_stats.sh [PRG]" >&2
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
            echo "FAIL verify_stats: PRG binary not executable: $PRG" >&2
            echo "VERIFY STATS 0/1"; exit 1
        fi ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_stats: PRG binary not found: $PRG" >&2
            echo "VERIFY STATS 0/1"; exit 1
        fi ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-stats.XXXXXX") || {
    echo "FAIL verify_stats: cannot create temp dir" >&2
    echo "VERIFY STATS 0/1"; exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Corpus. tree: a.txt 27B (3 occ/2 lines), b.txt 4B (no 'n'
# at all: memchr prefilter skip), sub/c.txt 28B no trailing
# LF (4 occ/2 lines), empty.txt 0B. Totals: 7/4/4/59.
mkdir -p "$tmp/tree/sub" "$tmp/bindir" "$tmp/hdir" "$tmp/emptydir" || exit 1
printf 'needle needle\nplain\nneedle\n' >"$tmp/tree/a.txt"
printf 'xyz\n' >"$tmp/tree/b.txt"
printf 'xneedle\nneedle needle needle' >"$tmp/tree/sub/c.txt"
: >"$tmp/tree/empty.txt"
printf 'needle bin\0x\nneedle bin2\n' >"$tmp/bindir/data.bin"
printf 'needle vis\n' >"$tmp/bindir/vis.txt"
printf 'needle\n' >"$tmp/hdir/.hid.txt"
printf 'needle\n' >"$tmp/hdir/vis.txt"
# mmap path (1MiB..16MiB) and streaming path (>=16MiB):
# 3 occurrences on 2 lines each; byte totals from wc -c.
awk 'BEGIN { print "needle needle";
    s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<20000;i++) print s; print "needle" }' >"$tmp/mmap.txt"
awk 'BEGIN { print "needle needle";
    s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<270000;i++) print s; print "needle" }' >"$tmp/stream.txt"
cd "$tmp" || exit 1
for f in tree/a.txt tree/sub/c.txt bindir/data.bin mmap.txt stream.txt; do
    [ -s "$f" ] || { echo "FAIL verify_stats: fixture missing: $f" >&2
        echo "VERIFY STATS 0/1"; exit 1; }
done
mmap_bytes=$(wc -c <mmap.txt | tr -d '[:space:]')
stream_bytes=$(wc -c <stream.txt | tr -d '[:space:]')

pass=0; fail=0
report_fail() { # <name> <want-exit> <got-exit>
    echo "FAIL verify_stats/$1: exit $3, expected $2"
    echo "--- expected stdout ---"; head -c 2048 "$tmp/exp"
    echo "--- actual stdout ---"; head -c 2048 "$tmp/out"
    echo "--- actual stderr ---"; head -c 2048 "$tmp/err"
    echo "--- end ---"
    fail=$((fail + 1))
}
# check <name> <want-exit> <expected-stdout-\n-escapes> <args...>
# Byte-exact; stderr must be empty.
check() {
    _n=$1; _w=$2; printf '%b' "$3" >"$tmp/exp"; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    if [ "$_c" -eq "$_w" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_stats/$_n"; pass=$((pass + 1))
    else report_fail "$_n" "$_w" "$_c"; fi
}
# check_err <name> <want-exit> <expected-stdout> <args...>
# Byte-exact stdout, stderr must be non-empty.
check_err() {
    _n=$1; _w=$2; printf '%b' "$3" >"$tmp/exp"; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
    if [ "$_c" -eq "$_w" ] && [ -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_stats/$_n"; pass=$((pass + 1))
    else report_fail "$_n" "$_w" "$_c"; fi
}

TREE='7 matches\n4 matched lines\n4 files searched\n59 bytes searched\n'
A='3 matches\n2 matched lines\n1 files searched\n27 bytes searched\n'
A_OUT='tree/a.txt:needle needle\ntree/a.txt:needle\n'
TREE_OUT='tree/a.txt:needle needle\ntree/a.txt:needle\ntree/sub/c.txt:xneedle\ntree/sub/c.txt:needle needle needle\n'

# --- core totals ---------------------------------------------------
check tree_plain       0 "$TREE_OUT$TREE" --stats needle tree
check single_file      0 "$A_OUT$A" --stats needle tree/a.txt
check nomatch_tree     1 '0 matches\n0 matched lines\n4 files searched\n59 bytes searched\n' \
    --stats zzz_no_such_needle tree
check empty_file       1 '0 matches\n0 matched lines\n1 files searched\n0 bytes searched\n' \
    --stats needle tree/empty.txt
check empty_dir        1 '0 matches\n0 matched lines\n0 files searched\n0 bytes searched\n' \
    --stats needle emptydir
check duplicate_file   0 "$A_OUT$A_OUT"'6 matches\n4 matched lines\n2 files searched\n54 bytes searched\n' \
    --stats needle tree/a.txt tree/a.txt
check repeated_flag    0 "$A_OUT$A" --stats --stats needle tree/a.txt
check no_stats_absent  0 "$A_OUT" needle tree/a.txt
check regex_occ        0 "$A_OUT$A" --stats 'nee+dle' tree/a.txt
check alternation_occ  0 'tree/a.txt:needle needle\ntree/a.txt:plain\ntree/a.txt:needle\n4 matches\n3 matched lines\n1 files searched\n27 bytes searched\n' \
    --stats 'needle|plain' tree/a.txt
check icase_occ        0 "$A_OUT$A" --stats -i NEEDLE tree/a.txt
check sortr_totals     0 'tree/sub/c.txt:xneedle\ntree/sub/c.txt:needle needle needle\ntree/a.txt:needle needle\ntree/a.txt:needle\n'"$TREE" \
    --stats --sortr path needle tree
check parallel_j4      0 "$TREE_OUT$TREE" --stats -j4 needle tree
check pre_cat          0 "$A_OUT$A" --stats --pre cat needle tree/a.txt

# --- output modes: totals follow the search, not the printout -----
check count_mode       0 'tree/a.txt:2\ntree/sub/c.txt:2\n'"$TREE" \
    --stats -c needle tree
check count_matches    0 'tree/a.txt:3\ntree/sub/c.txt:4\n'"$TREE" \
    --stats --count-matches needle tree
check list_mode        0 'tree/a.txt\ntree/sub/c.txt\n'"$TREE" \
    --stats -l needle tree
check files_without    0 'tree/b.txt\ntree/empty.txt\n'"$TREE" \
    --stats --files-without-match needle tree
check include_zero     1 'tree/b.txt:0\n0 matches\n0 matched lines\n1 files searched\n4 bytes searched\n' \
    --stats -c --include-zero needle tree/b.txt
check invert_some      0 'tree/a.txt:plain\n0 matches\n1 matched lines\n1 files searched\n27 bytes searched\n' \
    --stats -v needle tree/a.txt
check invert_all       0 'tree/a.txt:needle needle\ntree/a.txt:plain\ntree/a.txt:needle\n0 matches\n3 matched lines\n1 files searched\n27 bytes searched\n' \
    --stats -v zzz_no_such_needle tree/a.txt
check only_matching    0 'tree/a.txt:1:needle\ntree/a.txt:1:needle\ntree/a.txt:3:needle\n'"$A" \
    --stats -H -n -o needle tree/a.txt
check context_no_inflate 0 'tree/a.txt:needle needle\ntree/a.txt-plain\ntree/a.txt:needle\n'"$A" \
    --stats -C1 needle tree/a.txt
check replace_original 0 'tree/a.txt:X X\ntree/a.txt:X\n'"$A" \
    --stats -r X needle tree/a.txt
check maxcount_1_tree  0 'tree/a.txt:needle needle\ntree/sub/c.txt:xneedle\n3 matches\n2 matched lines\n4 files searched\n59 bytes searched\n' \
    --stats -m1 needle tree
check maxcount_0       1 '0 matches\n0 matched lines\n1 files searched\n27 bytes searched\n' \
    --stats -m0 needle tree/a.txt
check files_no_stats   0 'tree/a.txt\ntree/b.txt\ntree/empty.txt\ntree/sub/c.txt\n' \
    --stats --files tree
check files_empty_no_stats 1 '' --stats --files emptydir

# --- what is (not) searched ----------------------------------------
check binary_skipped   0 'bindir/vis.txt:needle vis\n1 matches\n1 matched lines\n1 files searched\n11 bytes searched\n' \
    --stats needle bindir
check binary_text      0 'bindir/data.bin:needle bin\0x\nbindir/data.bin:needle bin2\nbindir/vis.txt:needle vis\n3 matches\n3 matched lines\n2 files searched\n36 bytes searched\n' \
    --stats -a needle bindir
check binary_explicit  0 'binary file matches (found "\\0" byte around offset 10)\n2 matches\n2 matched lines\n1 files searched\n25 bytes searched\n' \
    --stats needle bindir/data.bin
check hidden_skipped   0 'hdir/vis.txt:needle\n1 matches\n1 matched lines\n1 files searched\n7 bytes searched\n' \
    --stats needle hdir
check hidden_included  0 'hdir/.hid.txt:needle\nhdir/vis.txt:needle\n2 matches\n2 matched lines\n2 files searched\n14 bytes searched\n' \
    --stats --hidden needle hdir
check glob_txt         0 'bindir/vis.txt:needle vis\n1 matches\n1 matched lines\n1 files searched\n11 bytes searched\n' \
    --stats -g '*.txt' needle bindir
check glob_bin_text    0 'bindir/data.bin:needle bin\0x\nbindir/data.bin:needle bin2\n2 matches\n2 matched lines\n1 files searched\n25 bytes searched\n' \
    --stats -a -g '*.bin' needle bindir
check max_filesize_10  1 '0 matches\n0 matched lines\n2 files searched\n4 bytes searched\n' \
    --stats --max-filesize 10 needle tree
check max_filesize_27  0 "$A_OUT"'3 matches\n2 matched lines\n3 files searched\n31 bytes searched\n' \
    --stats --max-filesize 27 needle tree

# --- stdin / errors --------------------------------------------------
printf '%b' '-:needle needle\ntree/a.txt:needle needle\ntree/a.txt:needle\n5 matches\n3 matched lines\n2 files searched\n41 bytes searched\n' >"$tmp/exp"
printf 'needle needle\n' | "$PRG" --stats needle - tree/a.txt \
    >"$tmp/out" 2>"$tmp/err"; _c=$?
if [ "$_c" -eq 0 ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
    echo "PASS verify_stats/stdin_plus_file"; pass=$((pass + 1))
else report_fail stdin_plus_file 0 "$_c"; fi
printf '%b' '-:needle needle\n'"$TREE_OUT"'9 matches\n5 matched lines\n5 files searched\n73 bytes searched\n' >"$tmp/exp"
printf 'needle needle\n' | "$PRG" --stats -j4 needle - tree \
    >"$tmp/out" 2>"$tmp/err"; _c=$?
if [ "$_c" -eq 0 ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
    echo "PASS verify_stats/stdin_plus_parallel"; pass=$((pass + 1))
else report_fail stdin_plus_parallel 0 "$_c"; fi
check_err missing_plus_match 2 "$A_OUT$A" \
    --stats needle tree/a.txt no_such_path_xyz
check_err missing_only 2 '0 matches\n0 matched lines\n0 files searched\n0 bytes searched\n' \
    --stats needle no_such_path_xyz
check no_stats_flag 0 "$A_OUT" --stats --no-stats needle tree/a.txt
check_err stats_eq_value 2 '' --stats=1 needle tree/a.txt

# --- -q quirks --------------------------------------------------------
check quiet_match      0 '2 matches\n0 matched lines\n0 files searched\n0 bytes searched\n' \
    --stats -q needle tree/a.txt
check quiet_count      0 '2 matches\n0 matched lines\n0 files searched\n0 bytes searched\n' \
    --stats -q -c needle tree/a.txt
check quiet_invert     0 '0 matches\n0 matched lines\n0 files searched\n0 bytes searched\n' \
    --stats -q -v needle tree/a.txt
check quiet_nomatch    1 '0 matches\n0 matched lines\n4 files searched\n59 bytes searched\n' \
    --stats -q zzz_no_such_needle tree
check quiet_multiline  0 '3 matches\n3 matched lines\n1 files searched\n27 bytes searched\n' --stats -q -U needle tree/a.txt

# --- multiline ---------------------------------------------------------
check multiline_span   0 'tree/a.txt:needle needle\ntree/a.txt:plain\n1 matches\n2 matched lines\n1 files searched\n27 bytes searched\n' \
    --stats -U 'needle\nplain' tree/a.txt
# -U matched lines sum lines touched per match: line 1 counts twice.
check multiline_occ    0 "$A_OUT"'3 matches\n3 matched lines\n1 files searched\n27 bytes searched\n' --stats -U needle tree/a.txt

# --- json + stats: summary first, plain block after, numbers agree ---
"$PRG" --json --stats needle tree/a.txt >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
printf '%b' "$A" >"$tmp/exp"; tail -n 4 "$tmp/out" >"$tmp/tail"
if [ "$_c" -eq 0 ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/tail" \
    && grep -qF '"type":"summary"' "$tmp/out" \
    && grep -qF '"searches":1,"searches_with_match":1,"bytes_searched":27' "$tmp/out" \
    && grep -qF '"matched_lines":2,"matches":3' "$tmp/out"; then
    echo "PASS verify_stats/json_stats_agree"; pass=$((pass + 1))
else report_fail json_stats_agree 0 "$_c"; fi
"$PRG" --json --stats zzz_no_such_needle tree/b.txt >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
printf '%b' '0 matches\n0 matched lines\n1 files searched\n4 bytes searched\n' >"$tmp/exp"
tail -n 4 "$tmp/out" >"$tmp/tail"
if [ "$_c" -eq 1 ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/tail" \
    && grep -qF '"searches":1,"searches_with_match":0,"bytes_searched":4' "$tmp/out" \
    && grep -qF '"matched_lines":0,"matches":0' "$tmp/out"; then
    echo "PASS verify_stats/json_stats_nomatch"; pass=$((pass + 1))
else report_fail json_stats_nomatch 1 "$_c"; fi
"$PRG" --json --stats -q needle tree/a.txt >"$tmp/out" 2>"$tmp/err" </dev/null; _c=$?
printf '%b' "$A" >"$tmp/exp"; tail -n 4 "$tmp/out" >"$tmp/tail"
if [ "$_c" -eq 0 ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/tail"; then
    echo "PASS verify_stats/json_quiet_full_totals"; pass=$((pass + 1))
else report_fail json_quiet_full_totals 0 "$_c"; fi

# --- large-file paths --------------------------------------------------
check mmap_counts      0 "mmap.txt:needle needle\nmmap.txt:needle\n3 matches\n2 matched lines\n1 files searched\n$mmap_bytes bytes searched\n" \
    --stats needle mmap.txt
check stream_matches_zero 0 "stream.txt:needle needle\nstream.txt:needle\n3 matches\n2 matched lines\n1 files searched\n$stream_bytes bytes searched\n" \
    --stats needle stream.txt
check stream_count_mode 0 "stream.txt:2\n3 matches\n2 matched lines\n1 files searched\n$stream_bytes bytes searched\n" \
    --stats -c needle stream.txt

total=$((pass + fail))
echo "VERIFY STATS $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
