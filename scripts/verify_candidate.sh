#!/bin/sh
# verify_candidate.sh -- Step 9 candidate-line iteration gate.
#
# search_buf-er candidate poth: required-literal prefilter
# hit-wala line-i shudhu line_match/print/count-e jay, baki
# line skip. Ei script shei pother ortho pin kore: lineno
# (fank periye), -c/--count-matches/-l/-L/-q/-m/-o/stats,
# regex candidate kintu match na, CRLF, --null-data, shesh
# line-e newline na thaka, ek line-e ekadhik hit, ar
# invert fallback. Fol purono per-line loop-er ek-i hote hobe.
#
# Usage: PRG=./pirbaba-ripgrep sh scripts/verify_candidate.sh [PRG]
# Last line: VERIFY CANDIDATE <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help) echo "usage: PRG=./pirbaba-ripgrep sh scripts/verify_candidate.sh [PRG]"; exit 0 ;;
esac
[ "$#" -gt 1 ] && { echo "verify_candidate: too many arguments" >&2; exit 2; }
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;
    */*) PRG="$(pwd)/$PRG" ;;
    *) ;;
esac
case "$PRG" in
    */*) [ -f "$PRG" ] && [ -x "$PRG" ] || { echo "FAIL verify_candidate: PRG not executable: $PRG" >&2; echo "VERIFY CANDIDATE 0/1"; exit 1; } ;;
    *) command -v "$PRG" >/dev/null 2>&1 || { echo "FAIL verify_candidate: PRG not found: $PRG" >&2; echo "VERIFY CANDIDATE 0/1"; exit 1; } ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-candidate.XXXXXX") || { echo "VERIFY CANDIDATE 0/1"; exit 1; }
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || exit 1

# a.txt: match line 2,4,5 (occ 1+2+1=4); line 3 "needl"
# prefilter candidate kintu regex 'needl.'-e match na;
# shesh line-e trailing newline nai.
printf 'alpha\nbeta needle one\nneedl\ndelta needle two needle\nomega needle' >a.txt
printf 'plain\ngamma\n' >b.txt
printf 'x\r\ny needle\r\nz\r\n' >c.txt
printf 'alpha\0beta needle\0gamma\0' >n.dat
printf 'needles here\nneedle here\n' >w.txt
printf 'needleX needleomega\n' >s.txt

pass=0 fail=0
# check NAME CODE EXPECTED ARGS... -- stdout byte-exact (printf %b)
check() {
    _name=$1 _code=$2 _want=$3; shift 3
    "$PRG" "$@" >out 2>err </dev/null; _c=$?
    printf '%b' "$_want" >want
    if [ "$_c" -eq "$_code" ] && cmp -s out want && [ ! -s err ]; then
        pass=$((pass + 1)); printf 'ok %d - %s\n' $((pass + fail)) "$_name"
    else
        fail=$((fail + 1))
        printf 'not ok %d - %s (exit %s want %s)\n' $((pass + fail)) "$_name" "$_c" "$_code" >&2
        printf 'want:\n' >&2; cat want >&2
        printf 'got:\n' >&2; cat out >&2
        [ -s err ] && { printf 'stderr:\n' >&2; cat err >&2; }
    fi
}

PLAIN='a.txt:2:beta needle one\na.txt:4:delta needle two needle\na.txt:5:omega needle\n'
check plain_lineno        0 "$PLAIN" -n needle a.txt
check regex_prefilter     0 "$PLAIN" -n 'needl.' a.txt
check regex_anchor        0 'a.txt:2:beta needle one\n' -n 'one$' a.txt
check fixed               0 "$PLAIN" -F -n needle a.txt
check icase               0 "$PLAIN" -i -n NEEDLE a.txt
check count_lines         0 'a.txt:3\n' -c needle a.txt
check count_matches       0 'a.txt:4\n' --count-matches needle a.txt
check files_with          0 'a.txt\n' -l needle a.txt b.txt
check files_without       0 'b.txt\n' --files-without-match needle a.txt b.txt
check max_count_1         0 'a.txt:2:beta needle one\n' -m1 -n needle a.txt
check max_count_0         1 '' -m0 -n needle a.txt
check only_matching       0 'a.txt:needle\na.txt:needle\na.txt:needle\na.txt:needle\n' -o needle a.txt
check quiet_match         0 '' -q needle a.txt
check quiet_nomatch       1 '' -q zzz_no_such a.txt
check word                0 'w.txt:2:needle here\n' -w -n needle w.txt
check invert_fallback     0 'a.txt:1:alpha\na.txt:3:needl\n' -v -n needle a.txt
check crlf                0 'c.txt:2:y needle\r\n' -n needle c.txt
check anchored_fallback   0 's.txt:1:needleX needleomega\n' -n 'needle[^ ]*omega' s.txt
check anchored_span       0 's.txt:needleomega\n' -o 'needle[^ ]*omega' s.txt
check byte_offset         0 'a.txt:2:6:beta needle one\na.txt:4:28:delta needle two needle\na.txt:5:52:omega needle\n' -b -n needle a.txt

# --null-data: terminator NUL; tr diye LF kore milao.
"$PRG" --null-data -n needle n.dat >out 2>err </dev/null; _c=$?
tr '\0' '\n' <out >out2
printf 'n.dat:2:beta needle\n' >want
if [ "$_c" -eq 0 ] && cmp -s out2 want && [ ! -s err ]; then
    pass=$((pass + 1)); printf 'ok %d - null_data\n' $((pass + fail))
else
    fail=$((fail + 1)); printf 'not ok %d - null_data (exit %s)\n' $((pass + fail)) "$_c" >&2
    cat out2 >&2
fi

# --stats: match line-gulo + 4 number. a.txt byte gona:
# 6+16+6+24+12 = 64.
check stats               0 "a.txt:beta needle one\na.txt:delta needle two needle\na.txt:omega needle\n4 matches\n3 matched lines\n1 files searched\n64 bytes searched\n" --stats needle a.txt

echo "VERIFY CANDIDATE $pass/$((pass + fail))"
[ "$fail" -eq 0 ]
