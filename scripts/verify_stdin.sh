#!/usr/bin/env bash
# verify_stdin.sh -- Step 6 stdin-search verification: the modes
# and labels around stdin, beyond wired_cases.sh basics (plain
# match, '-' match, unterminated final line, empty input, bare
# -c, -m cap) and step4_cases trim_stdin.
#
# Pinned contract (current binary, src/main.prr run_search /
# search_buf; NOT all of it is upstream rg parity):
#   - no PATH: stdin searched, bare lines, bare counts.
#   - PATH '-': stdin searched with literal '-' as its label
#     ("-:line", "-:count", "-:needle" for -o, "-" for -l);
#     upstream would print bare / "<stdin>".
#   - -H/--heading/-l with no PATH: no label is invented
#     (-H and --heading stay bare, -l prints nothing, exit 0).
#   - '-' is searched inline while argv paths are scanned,
#     files afterwards: mixed file+'-' output is stdin-first
#     in either argument order. A second '-' sees EOF: its
#     matches/count are not repeated.
#   - -f - takes patterns from stdin, then searches named
#     files; -e PAT - searches stdin; '--' lets the pattern
#     itself start with '-'.
#   - stdin is searched as given: NUL bytes do not skip it,
#     CRLF line endings print without the CR, input larger
#     than the 1MiB initial buffer / 256KiB read chunks is
#     read to EOF (also from a slow chunked pipe).
#   - counts: --count-matches counts occurrences (3), -c
#     counts matching lines (2), --include-zero prints "-:0",
#     --stats/--json report matches/matched-lines/bytes for
#     stdin (json path is "<stdin>" even for '-').
#
# Usage: PRG=./pirbaba-ripgrep bash scripts/verify_stdin.sh
# Env: PRG (default ./pirbaba-ripgrep); a positional arg
# overrides it. Missing/non-executable PRG is a FAIL. Prints
# PASS/FAIL counts; exit non-zero on any failure. Every case
# also requires empty stderr. RIPGREP_CONFIG_PATH is unset so
# a caller config cannot change what is measured.

set -u
unset RIPGREP_CONFIG_PATH

PRG="${1:-${PRG:-./pirbaba-ripgrep}}"
pass=0 fail=0
runnable() { case "$1" in */*) [ -f "$1" ] && [ -x "$1" ] ;; *) command -v "$1" >/dev/null 2>&1 ;; esac; }
case "$PRG" in */*) case "$PRG" in /*) ;; *) PRG="$PWD/${PRG#./}" ;; esac ;; esac

if ! runnable "$PRG"; then
    echo "FAIL verify_stdin: PRG not executable: $PRG" >&2
    echo "verify_stdin: PASS 0 FAIL 1"
    exit 1
fi

tmp="$(mktemp -d)" || { echo "verify_stdin: PASS 0 FAIL 1"; exit 1; }
tmp="$(CDPATH= cd -- "$tmp" && pwd)" || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || exit 1

# Standard input fixture: 2 matching lines, 3 occurrences,
# 33 bytes. a.txt is the mixed-source partner (1 match).
printf 'alpha needle\nplain\nneedle needle\n' >std.in
printf 'file needle\n' >a.txt
printf 'plain\nnothing here\n' >none.in

# check <name> <want-exit> <args...>: stdin from $in (default
# std.in), expected stdout byte-exact in exp, stderr empty.
in=std.in
check() {
    local name=$1 want=$2 code
    shift 2
    "$PRG" "$@" >out 2>err <"$in"; code=$?
    if [ "$code" -eq "$want" ] && [ ! -s err ] && cmp -s exp out; then
        pass=$((pass + 1)); echo "PASS verify_stdin/$name"
    else
        fail=$((fail + 1))
        echo "FAIL verify_stdin/$name: exit $code want $want"
        echo "--- expected ---"; cat -v exp
        echo "--- stdout ---"; cat -v out
        echo "--- stderr ---"; cat -v err
        echo "--- end ---"
    fi
}

# --- labels: no path vs '-' vs forced/suppressed filename ----
printf '1:alpha needle\n3:needle needle\n' >exp
check line_number_no_path 0 -n needle
printf -- '-:1:alpha needle\n-:3:needle needle\n' >exp
check line_number_dash 0 -n needle -
printf 'alpha needle\nneedle needle\n' >exp
check no_filename_dash 0 --no-filename needle -
check with_filename_no_path_bare 0 -H needle
check heading_no_path_bare 0 --heading needle
printf -- '-\nalpha needle\nneedle needle\n' >exp
check heading_dash_label 0 --heading needle -

# --- counts: lines vs occurrences, zero handling -------------
printf -- '-:2\n' >exp
check count_dash 0 -c needle -
printf '3\n' >exp
check count_matches_no_path 0 --count-matches needle
printf -- '-:3\n' >exp
check count_matches_dash 0 --count-matches needle -
in=none.in
printf '0\n' >exp
check count_matches_no_match_zero 1 --count-matches needle
printf -- '-:0\n' >exp
check include_zero_count_dash 1 --include-zero -c needle -
in=std.in

# --- file-list modes on stdin --------------------------------
printf -- '-\n' >exp
check files_with_matches_dash 0 -l needle -
: >exp
check files_with_matches_no_path_empty 0 -l needle
check files_without_match_dash_match 1 --files-without-match needle -
in=none.in
printf -- '-\n' >exp
check files_without_match_dash_no_match 0 --files-without-match needle -
in=std.in
printf -- '-\000' >exp
check null_files_with_matches_dash 0 --null -l needle -

# --- per-match / position prefixes ---------------------------
printf 'needle\nneedle\nneedle\n' >exp
check only_matching_no_path 0 -o needle
printf -- '-:needle\n-:needle\n-:needle\n' >exp
check only_matching_dash 0 -o needle -
printf '1:7:alpha needle\n3:1:needle needle\n' >exp
check column_line_number_no_path 0 -n --column needle
printf '0:alpha needle\n19:needle needle\n' >exp
check byte_offset_no_path 0 -b needle
printf '1:7:alpha needle\n3:1:needle needle\n3:8:needle needle\n' >exp
check vimgrep_no_path 0 --vimgrep needle
printf -- '-:1:7:alpha needle\n-:3:1:needle needle\n-:3:8:needle needle\n' >exp
check vimgrep_dash 0 --vimgrep needle -

# --- context, invert, quiet ----------------------------------
printf 'before\nneedle mid\nafter\nx\ny\nbefore2\nneedle end\nafter2\n' >ctx.in
printf '1-before\n2:needle mid\n3-after\n--\n6-before2\n7:needle end\n8-after2\n' >exp
in=ctx.in
check context_before_after_no_path 0 -B1 -A1 -n needle
in=std.in
printf 'plain\n' >exp
check invert_no_path 0 -v needle
: >exp
check quiet_match 0 -q needle
in=none.in
check quiet_no_match 1 -q needle
in=std.in

# --- mixed sources and repeated '-' --------------------------
printf -- '-:alpha needle\n-:needle needle\na.txt:file needle\n' >exp
check mixed_file_then_dash_stdin_first 0 needle a.txt -
check mixed_dash_then_file_stdin_first 0 needle - a.txt
printf -- '-:alpha needle\n-:needle needle\n' >exp
check double_dash_searched_once 0 needle - -
printf -- '-:2\n' >exp
check double_dash_count_once 0 -c needle - -

# --- pattern sources -----------------------------------------
printf 'needle\n' >pat.in
printf 'a.txt:file needle\n' >exp
in=pat.in
check pattern_file_stdin_search_file 0 -f - a.txt
in=std.in
printf -- '-:alpha needle\n-:needle needle\n' >exp
check regexp_flag_dash_path 0 -e needle -
printf -- '-needle x\nplain\n' >dashpat.in
printf -- '-needle x\n' >exp
in=dashpat.in
check dash_pattern_no_path 0 -- -needle
in=std.in

# --- stdin bytes as given ------------------------------------
printf 'a\000needle\nneedle\n' >bin.in
cp bin.in exp
in=bin.in
check binary_nul_stdin_not_skipped 0 needle
printf 'needle one\r\nplain\r\nneedle two\r\n' >crlf.in
printf 'needle one\r\nneedle two\r\n' >exp
in=crlf.in
check crlf_stdin_cr_kept 0 needle
in=std.in

# --- stats / json counts for stdin ---------------------------
printf 'alpha needle\nneedle needle\n3 matches\n2 matched lines\n1 files searched\n33 bytes searched\n' >exp
check stats_stdin_counts 0 --stats needle

"$PRG" --json needle - >out 2>err <std.in; code=$?
json_ok=1
[ "$code" -eq 0 ] || json_ok=0
[ ! -s err ] || json_ok=0
[ "$(wc -l <out | tr -d '[:space:]')" -eq 5 ] || json_ok=0
grep -qF '"type":"begin","data":{"path":{"text":"<stdin>"}}' out || json_ok=0
grep -qF '"matched_lines":2,"matches":3' out || json_ok=0
grep -qF '"bytes_searched":33' out || json_ok=0
if [ "$json_ok" -eq 1 ]; then
    pass=$((pass + 1)); echo "PASS verify_stdin/json_dash_counts"
else
    fail=$((fail + 1)); echo "FAIL verify_stdin/json_dash_counts: exit $code"
    cat -v out; cat -v err
fi

# --- large stdin: past 1MiB buffer and 256KiB read chunks ----
awk 'BEGIN {
    print "needle first"
    line = ""; for (i = 0; i < 63; i++) line = line "x"
    for (i = 0; i < 20000; i++) print line
    print "needle last"
}' >big.in
printf '2\n' >exp
in=big.in
check large_stdin_count 0 -c needle
in=std.in

# --- slow chunked pipe: must read to EOF, not first chunk ----
printf 'alpha needle\nneedle hay\n' >exp
{ printf 'alpha needle\n'; sleep 0.05; printf 'plain\nneedle hay\n'; } \
    | "$PRG" needle >out 2>err; code=$?
if [ "$code" -eq 0 ] && [ ! -s err ] && cmp -s exp out; then
    pass=$((pass + 1)); echo "PASS verify_stdin/chunked_pipe_read_to_eof"
else
    fail=$((fail + 1)); echo "FAIL verify_stdin/chunked_pipe_read_to_eof: exit $code"
    cat -v out; cat -v err
fi

echo "verify_stdin: PASS $pass FAIL $fail"
[ "$fail" -eq 0 ]
