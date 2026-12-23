#!/bin/sh
# verify_step20.sh -- Step 20 gate: rarest-byte anchor,
# literal-only VM skip, PCRE2 candidate prefilter (sequential,
# R35 parallel na), plain-print fast path.
# Usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step20.sh
set -u
unset RIPGREP_CONFIG_PATH
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step20.XXXXXX") || { echo "VERIFY STEP20 0/1"; exit 1; }
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
cd "$tmp" || exit 1
pass=0; fail=0
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_step20/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step20/$_name: exit $_code (want $_want)"
        echo "--- expected ---"; cat "$tmp/exp"
        echo "--- actual ---"; cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}
ident() {
    _name=$1; shift
    "$PRG" -j 1 "$@" >"$tmp/j1.out" 2>"$tmp/j1.err" </dev/null; _a=$?
    "$PRG" -j 4 "$@" >"$tmp/j4.out" 2>"$tmp/j4.err" </dev/null; _b=$?
    if [ "$_a" -eq "$_b" ] && cmp -s "$tmp/j1.out" "$tmp/j4.out" && [ ! -s "$tmp/j4.err" ]; then
        echo "PASS verify_step20/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step20/$_name: j1=$_a j4=$_b"
        cmp "$tmp/j1.out" "$tmp/j4.out" || true
        cat "$tmp/j4.err"
        fail=$((fail + 1))
    fi
}
check version 0 'pirbaba-ripgrep 0.24.0 (Step 24)\n' --version

# Anchor: e-bhora line, asol needle pore; mithya anchor (d)
# wala line-o ache. Overlap anchor: zaz / eqe.
printf 'eeeeeeeeee the lazy dog\nfinds the haystack\nxx needle yy\nneedle at start\nend needle\n' >a.txt
check anchor_needle 0 'a.txt:xx needle yy\na.txt:needle at start\na.txt:end needle\n' needle a.txt
check anchor_fixed 0 'a.txt:xx needle yy\na.txt:needle at start\na.txt:end needle\n' -F needle a.txt
printf 'zzaz\nzaz\nazaz\n' >b.txt
check anchor_overlap 0 'b.txt:zzaz\nb.txt:zaz\nb.txt:azaz\n' -F zaz b.txt
printf 'eqxeqe\neeee\nxeqe\n' >c.txt
check anchor_middle 0 'c.txt:eqxeqe\nc.txt:xeqe\n' -F eqe c.txt
check anchor_nomatch 1 '' -F qaq a.txt

# Literal-only VM skip: ^ pin, $ fallback, -w/-x/-i fallback.
check lit_caret 0 'a.txt:needle at start\n' '^needle' a.txt
check lit_dollar 0 'a.txt:end needle\n' 'needle$' a.txt
check lit_word 0 'a.txt:xx needle yy\na.txt:needle at start\na.txt:end needle\n' -w needle a.txt
printf 'needle\nxneedle\n' >d.txt
check lit_whole 0 'd.txt:needle\n' -x needle d.txt
check lit_icase 0 'a.txt:xx needle yy\na.txt:needle at start\na.txt:end needle\n' -i NEEDLE a.txt
check regex_dot 0 'a.txt:xx needle yy\na.txt:needle at start\na.txt:end needle\n' 'needl.' a.txt

# Plain print fast path + fallback mode-gulo okkhoto.
check plain_lineno 0 'a.txt:3:xx needle yy\na.txt:4:needle at start\na.txt:5:end needle\n' -n needle a.txt
check plain_nofilename 0 'xx needle yy\nneedle at start\nend needle\n' --no-filename needle a.txt
check plain_color_never 0 'a.txt:xx needle yy\na.txt:needle at start\na.txt:end needle\n' --color=never needle a.txt
check plain_context 0 'a.txt-finds the haystack\na.txt:xx needle yy\na.txt:needle at start\na.txt:end needle\n' -B 1 -A 0 needle a.txt
check plain_heading 0 'a.txt\nxx needle yy\nneedle at start\nend needle\n' --heading needle a.txt
check plain_column 0 'a.txt:3:4:xx needle yy\na.txt:4:1:needle at start\na.txt:5:5:end needle\n' --column needle a.txt

# PCRE2 candidate prefilter: lookahead/behind, alternation,
# optional group, icase fallback, context/count/only.
check pcre2_lookahead 0 'a.txt:xx needle yy\na.txt:needle at start\na.txt:end needle\n' -P 'needl(?=e)' a.txt
check pcre2_lookbehind 0 'a.txt:xx needle yy\na.txt:needle at start\na.txt:end needle\n' -P '(?<=nee)dle' a.txt
printf 'foo here\nneedle here\nbar\n' >e.txt
check pcre2_alternation 0 'e.txt:foo here\ne.txt:needle here\n' -P 'needle|foo' e.txt
check pcre2_optional 0 'e.txt:foo here\n' -P '(?:needle)?foo' e.txt
check pcre2_icase 0 'a.txt:xx needle yy\na.txt:needle at start\na.txt:end needle\n' -P -i 'NEEDL(?=E)' a.txt
check pcre2_count 0 'a.txt:3\n' -P -c 'needl(?=e)' a.txt
check pcre2_count_matches 0 'a.txt:3\n' -P --count-matches 'needl(?=e)' a.txt
check pcre2_only 0 'a.txt:needl\na.txt:needl\na.txt:needl\n' -P -o 'needl(?=e)' a.txt
check pcre2_context 0 'a.txt-finds the haystack\na.txt:xx needle yy\n' -P -B 1 -m 1 'needl(?=e)' a.txt
printf 'the the\nthe cat\n' >f.txt
check pcre2_backref_named 0 'f.txt:the the\n' -P '(?<word>\w+) \k<word>' f.txt
check pcre2_hex_escape 0 'f.txt:the the\nf.txt:the cat\n' -P '\x74he' f.txt

# Parallel identity (PCRE2 sequential dispatch-i thake, R35).
mkdir -p many
i=1
while [ "$i" -le 20 ]; do
    awk -v f="$i" 'BEGIN { for (n = 1; n <= 500; n++)
        printf "file %d line %d the quick brown fox needle haystack\n", f, n }' >"many/f$i.txt"
    i=$((i + 1))
done
ident parallel_needle needle many
ident parallel_pcre2 -P 'needl(?=e)' many
ident parallel_lineno -n needle many

total=$((pass + fail))
echo "VERIFY STEP20 $pass/$total"
[ "$fail" -eq 0 ]
