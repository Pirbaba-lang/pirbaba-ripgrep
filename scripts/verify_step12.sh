#!/bin/sh
# verify_step12.sh -- Step 12 gate: CRLF terminator semantics
# (--crlf reaches the engine, (?R)/(?-R) scoped, plain $/^/dot
# vs crlf $/^/dot, -o CRLF terminator + internal CR strip),
# -U -F -w/-x validation, unicode word neighbours (table
# subset: «/é/Bengali/Pc/ZWJ/No, invalid UTF-8 asymmetry
# -w fail vs \b coerce), \w/\W consumption (op25), POSIX
# ASCII-only, PCRE2 unicode-always + MULTILINE + (*CRLF),
# PCRE2 -U buffered, and exact bounded-window -U streaming
# (regex/PCRE2 across chunk boundaries, anchors, stats-bytes
# discriminator bounded vs unbounded/lookaround fallback).
# Expected stdout hardcoded byte-exact incl. \r; no rg needed.
# SIMD stays blocked (released Pirbaba 0.12.0, 0.13
# unreleased) -- nothing here fakes it.
#
# Usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step12.sh
# Last line: VERIFY STEP12 <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help) echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step12.sh [PRG]"; exit 0 ;;
esac
if [ "$#" -gt 1 ]; then echo "verify_step12: too many arguments" >&2; exit 2; fi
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
            echo "FAIL verify_step12: PRG binary not executable: $PRG" >&2
            echo "VERIFY STEP12 0/1"; exit 1
        fi ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_step12: PRG binary not found: $PRG" >&2
            echo "VERIFY STEP12 0/1"; exit 1
        fi ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step12.XXXXXX") || {
    echo "VERIFY STEP12 0/1"; exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# c.txt: 1 cat CRLF, 2 cat LF, 3 cat CR dog CRLF, 4 last cat CR (EOF)
printf 'cat\r\ncat\ncat\rdog\r\nlast cat\r' >"$tmp/c.txt"
printf 'cat\r\ndog\r\n' >"$tmp/m.txt"
printf 'cat\rdog\ncat\r\ndog\n' >"$tmp/lone.txt"
printf 'xcat cat catx\ncat\ncat cat\n' >"$tmp/f.txt"
printf 'xaaa aaa\n' >"$tmp/ov.txt"
printf 'aaaa\n' >"$tmp/ov2.txt"
printf '\ncat\n' >"$tmp/empty.txt"
# u.txt neighbour matrix, -w cat: lines 1,7; \bcat\b: 1,7,8,9
printf '%s\n' '«cat»' 'écat' 'caté' 'কcat' 'catক' '‿cat' '²cat' >"$tmp/u.txt"
printf 'cat\342\200\215\n\342\200\215cat\n' >>"$tmp/u.txt"
printf '\377cat\ncat\377\n' >>"$tmp/u.txt"
printf '%s\n' '«é কx ²y ‿z' >"$tmp/w.txt"
printf '\377a\377b\n' >"$tmp/inv.txt"
printf '%s\n' 'éab é' 'éab_1' 'abc' >"$tmp/posix.txt"
# big files >=16MiB: needle7 first line, filler, needle9 last
awk 'BEGIN { print "needle7";
    s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<270000;i++) print s; print "needle9" }' >"$tmp/big.txt"
# match crossing the 1MiB chunk boundary (start 1048573)
{ head -c 1048573 /dev/zero | tr '\0' 'x'; printf 'needle7\n';
  awk 'BEGIN { s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<260000;i++) print s; print "needle9" }'; } >"$tmp/bigcross.txt"
# -U -F -w streaming: reject xneedle, accept needle, first chunk
awk 'BEGIN { print "xneedle"; print "needle";
    s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<270000;i++) print s }' >"$tmp/bigfixed.txt"
for f in c.txt m.txt lone.txt f.txt u.txt w.txt big.txt bigcross.txt bigfixed.txt; do
    if [ ! -s "$tmp/$f" ]; then
        echo "FAIL verify_step12: fixture missing/empty: $f" >&2
        echo "VERIFY STEP12 0/1"; exit 1
    fi
done
cd "$tmp" || exit 1
bigsize=$(wc -c <big.txt | tr -d ' ')

pass=0
fail=0
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_step12/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step12/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat "$tmp/exp"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

check version 0 'pirbaba-ripgrep 0.15.1 (0.13.1 re-pin)\n' --version

# --- A: plain vs crlf $ ^ dot, (?R) scoped -------------------
check plain_dollar      0 'c.txt:2:cat\n' -H -n 'cat$' c.txt
check crlf_dollar       0 'c.txt:1:cat\r\nc.txt:2:cat\nc.txt:3:cat\rdog\r\nc.txt:4:last cat\r\r\n' -H -n --crlf 'cat$' c.txt
check inline_R_dollar   0 'c.txt:1:cat\r\nc.txt:2:cat\nc.txt:3:cat\rdog\r\nc.txt:4:last cat\r\n' -H -n '(?R)cat$' c.txt
check inline_noR_crlf   0 'c.txt:1:cat\r\nc.txt:2:cat\n' -H -n --crlf '(?-R)cat$' c.txt
check plain_dollar_cr   0 'c.txt:1:cat\r\nc.txt:3:cat\rdog\r\nc.txt:4:last cat\r\n' -H -n 'cat\r$|dog\r$' c.txt
check scoped_R_restore  1 '' -H -n -U '(?R:cat$\r\n)dog$' m.txt
check scoped_R_then_R   0 'm.txt:1:cat\r\nm.txt:2:dog\r\n' -H -n -U '(?R:cat$\r\n)(?R)dog$' m.txt
check bare_R_persists   0 'm.txt:1:cat\r\nm.txt:2:dog\r\n' -H -n -U '(?R)cat$\r\ndog$' m.txt
check crlf_bol_lone_cr  0 'lone.txt:1:cat\rdog\nlone.txt:3:dog\n' -H -n -U --crlf '^dog' lone.txt
check plain_bol         0 'lone.txt:3:dog\n' -H -n -U '^dog' lone.txt
check plain_dot_cr      0 'c.txt:3:cat\rdog\r\n' -H -n 'cat.dog' c.txt
check crlf_dot_cr_no    1 '' -H -n --crlf 'cat.dog' c.txt
check inline_R_dot_no   1 '' -H -n '(?R)cat.dog' c.txt
check dotall_dot_cr     0 'c.txt:3:cat\rdog\r\n' -H -n --crlf '(?s)cat.dog' c.txt
check only_crlf_term    0 'c.txt:1:cat\r\nc.txt:2:cat\r\nc.txt:3:cat\r\nc.txt:4:cat\r\n' -H -n -o --crlf 'cat' c.txt
check only_plain_term   0 'c.txt:1:cat\nc.txt:2:cat\nc.txt:3:cat\nc.txt:4:cat\n' -H -n -o 'cat' c.txt
check multi_only_crlf   0 'm.txt:1:cat\r\nm.txt:2:dog\r\n' -H -n -U -o --crlf 'cat\r\ndog' m.txt
check multi_only_plain  0 'm.txt:1:cat\r\nm.txt:2:dog\n' -H -n -U -o 'cat\r\ndog' m.txt
check pcre2_crlf_dollar 0 'c.txt:1:cat\r\nc.txt:2:cat\nc.txt:3:cat\rdog\r\nc.txt:4:last cat\r\r\n' -H -n -P --crlf 'cat$' c.txt
check pcre2_plain_dollar 0 'c.txt:2:cat\n' -H -n -P 'cat$' c.txt
check pcre2_multi_buffered 0 'm.txt:1:cat\r\nm.txt:2:dog\r\n' -H -n -U -P 'cat\r\ndog' m.txt
check pcre2_multi_anchor 0 'm.txt:2:dog\r\n' -H -n -U -P '^dog' m.txt

# --- A2: -U -F -w/-x -----------------------------------------
check multi_fixed_word  0 'f.txt:1:xcat cat catx\nf.txt:2:cat\nf.txt:3:cat cat\n' -H -n -U -F -w cat f.txt
check multi_fixed_word_only 0 'f.txt:1:cat\nf.txt:2:cat\nf.txt:3:cat\nf.txt:3:cat\n' -H -n -U -F -w -o cat f.txt
check multi_fixed_line  0 'f.txt:2:cat\n' -H -n -U -F -x cat f.txt
check multi_fixed_line2 0 'f.txt:3:cat cat\n' -H -n -U -F -x 'cat cat' f.txt
check multi_fixed_overlap 0 'ov.txt:1:aaa\n' -H -n -U -F -w -o aaa ov.txt
check multi_fixed_overlap_no 1 '' -H -n -U -F -w aa ov2.txt
check multi_fixed_empty_w 1 '' -H -n -U -F -w '' empty.txt
check multi_fixed_empty_x 1 '' -H -n -U -F -x '' empty.txt
check multi_fixed_x_crlf 0 'c.txt:1:cat\r\nc.txt:2:cat\nc.txt:3:cat\rdog\r\n' -H -n -U -F -x --crlf cat c.txt
check multi_fixed_x_plain 0 'c.txt:2:cat\n' -H -n -U -F -x cat c.txt
check multi_fixed_w_crlf 0 'c.txt:1:cat\r\nc.txt:2:cat\nc.txt:3:cat\rdog\r\nc.txt:4:last cat\r\r\n' -H -n -U -F -w --crlf cat c.txt

# --- B: unicode word neighbours + \w consumption + POSIX -----
check word_neighbours   0 'u.txt:1:«cat»\nu.txt:7:²cat\n' -H -n -w cat u.txt
check boundary_neighbours 0 'u.txt:1:«cat»\nu.txt:7:²cat\nu.txt:10:\377cat\nu.txt:11:cat\377\n' -H -n '\bcat\b' u.txt
check fixed_word_neighbours 0 'u.txt:1:«cat»\nu.txt:7:²cat\n' -H -n -F -w cat u.txt
check nouni_word_all    0 'u.txt:1:«cat»\nu.txt:2:écat\nu.txt:3:caté\nu.txt:4:কcat\nu.txt:5:catক\nu.txt:6:‿cat\nu.txt:7:²cat\nu.txt:8:cat\342\200\215\nu.txt:9:\342\200\215cat\nu.txt:10:\377cat\nu.txt:11:cat\377\n' -H -n --no-unicode -w cat u.txt
check inline_nouni_boundary 0 'u.txt:1:«cat»\nu.txt:2:écat\nu.txt:3:caté\nu.txt:4:কcat\nu.txt:5:catক\nu.txt:6:‿cat\nu.txt:7:²cat\nu.txt:8:cat\342\200\215\nu.txt:9:\342\200\215cat\nu.txt:10:\377cat\nu.txt:11:cat\377\n' -H -n '(?-u)\bcat\b' u.txt
check word_class_spans  0 'w.txt:1:é\nw.txt:1:কx\nw.txt:1:y\nw.txt:1:‿z\n' -H -n -o '\w+' w.txt
check nonword_class_spans 0 'w.txt:1:«\nw.txt:1: \nw.txt:1: ²\nw.txt:1: \n' -H -n -o '\W+' w.txt
check word_class_anchor 0 'u.txt:2:écat\nu.txt:3:caté\nu.txt:4:কcat\nu.txt:5:catক\nu.txt:6:‿cat\nu.txt:8:cat\342\200\215\nu.txt:9:\342\200\215cat\n' -H -n '^\w+$' u.txt
check word_class_in_class 0 'w.txt:1:é\nw.txt:1:কx\nw.txt:1:y\nw.txt:1:‿z\n' -H -n -o '[\w]+' w.txt
check neg_word_class    0 'w.txt:1:«\nw.txt:1: \nw.txt:1: ²\nw.txt:1: \n' -H -n -o '[^\w]+' w.txt
check word_class_invalid 0 'inv.txt:1:a\ninv.txt:1:b\n' -H -n -o '\w+' inv.txt
check nonword_invalid_no 1 '' -H -n '\W' inv.txt
check posix_alpha_ascii 0 'posix.txt:1:ab\nposix.txt:2:ab\nposix.txt:3:abc\n' -H -n -o '[[:alpha:]]+' posix.txt
check posix_word_ascii  0 'posix.txt:1:ab\nposix.txt:2:ab_1\nposix.txt:3:abc\n' -H -n -o '[[:word:]]+' posix.txt
check posix_alpha_anchor_no 1 '' -H -n '^[[:alpha:]]+$' w.txt
check pcre2_word_unicode 0 'w.txt:1:é\nw.txt:1:কx\nw.txt:1:²y\nw.txt:1:‿z\n' -H -n -P -o '\w+' w.txt
check pcre2_invalid_subject 0 'inv.txt:1:\377a\377b\n' -H -n -P 'a' inv.txt
check pcre2_word_neighbours 0 'w.txt:1:«é কx ²y ‿z\n' -H -n -P -w 'é' w.txt

# --- C: bounded streaming ------------------------------------
check stream_bounded_lines 0 'big.txt:1:needle7\nbig.txt:270002:needle9\n' -H -n -U 'needle[0-9]' big.txt
check stream_bounded_count 0 'big.txt:2\n' -H -U -c 'needle[0-9]' big.txt
check stream_bounded_cross 0 'bigcross.txt:1:needle7\nbigcross.txt:260002:needle9\n' -H -n -U -o 'needle[0-9]' bigcross.txt
check stream_bounded_anchor 0 'big.txt:1:needle7\nbig.txt:270002:needle9\n' -H -n -U '^needle[0-9]$' big.txt
check stream_pcre2_bounded 0 'big.txt:1:needle7\nbig.txt:270002:needle9\n' -H -n -U -P 'needle[0-9]' big.txt
check stream_fixed_word 0 'bigfixed.txt:2:needle\n' -H -n -U -F -w needle bigfixed.txt
check stream_stats_bounded 0 '1 matches\n1 matched lines\n1 files searched\n698000 bytes searched\n' -U -q --stats 'needle[0-9]' big.txt
check stream_stats_pcre2_bounded 0 '1 matches\n1 matched lines\n1 files searched\n698000 bytes searched\n' -U -P -q --stats 'needle[0-9]' big.txt
check stream_stats_fixed_word 0 '1 matches\n1 matched lines\n1 files searched\n698000 bytes searched\n' -U -F -w -q --stats needle bigfixed.txt
check stream_stats_unbounded_frontier 0 '1 matches\n1 matched lines\n1 files searched\n698000 bytes searched\n' -U -q --stats 'needle[0-9]*' big.txt
check stream_stats_lookaround_frontier 0 '1 matches\n1 matched lines\n1 files searched\n698000 bytes searched\n' -U -P -q --stats 'needle(?=[0-9])' big.txt
check stream_unbounded_output 0 'big.txt:1:needle7\nbig.txt:270002:needle9\n' -H -n -U 'needle[0-9]*' big.txt

total=$((pass + fail))
echo "VERIFY STEP12 $pass/$total"
[ "$fail" -eq 0 ]
