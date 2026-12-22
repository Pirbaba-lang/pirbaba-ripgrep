#!/bin/sh
# verify_step13.sh -- Step 13 gate: word-table block expansion
# (Armenian/Georgian/Ethiopic/Mongolian/Tibetan/Myanmar/Khmer/
# Lao/Sinhala/Malayalam/Indic/Latin-Ext-Additional/Greek-Ext/
# CJK-Ext-A/math/Adlam/circled), \d\D\s\S unicode (Nd +
# White_Space, --no-unicode byte mode, (?-u) scoped restore,
# class algebra, invalid-byte rule), PCRE2 ANYCRLF + always
# MULTILINE (lone-CR divergence fix), builtin unbounded -U
# frontier streaming (exact, O(live candidate + longest line)).
# SIMD blocked: released Pirbaba 0.12.0, 0.13 unreleased.
# Usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step13.sh
# Last line: VERIFY STEP13 <passed>/<total>
set -u
unset RIPGREP_CONFIG_PATH
case "${1:-}" in
    -h|--help) echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_step13.sh [PRG]"; exit 0 ;;
esac
if [ "$#" -gt 1 ]; then echo "verify_step13: too many arguments" >&2; exit 2; fi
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
            echo "FAIL verify_step13: PRG binary not executable: $PRG" >&2
            echo "VERIFY STEP13 0/1"; exit 1
        fi ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_step13: PRG binary not found: $PRG" >&2
            echo "VERIFY STEP13 0/1"; exit 1
        fi ;;
esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step13.XXXXXX") || {
    echo "VERIFY STEP13 0/1"; exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

printf 'cat\r\ncat\ncat\rdog\r\nlast cat\r' >"$tmp/c.txt"
printf 'cat\rdog\ncat\r\ndog\n' >"$tmp/lone.txt"
printf '%s\n' 'Հայերեն' 'ქართული' 'አማርኛ' 'ᠮᠣᠩᠭᠣᠯ' 'မြန်မာ' 'ខ្មែរ' 'ລາວ' 'සිංහල' 'മലയാളം' >"$tmp/scripts.txt"
printf '%s\n' 'བོད་' 'தமிழ் తెలుగు ಕನ್ನಡ ਪੰਜਾਬੀ ગુજરાતી ଓଡ଼ିଆ' 'tiếng ἄλφα' '𝐀𝐛𝟏𐐨𞤀' 'Ⓐⓐ①x' >"$tmp/scripts2.txt"
printf '%s\n' 'աcat' 'catա' 'cat' >"$tmp/neigh.txt"
printf '%s\n' 'a৫b7' '৫৫৫' '５𝟏' >"$tmp/d.txt"; printf '%s\n' '²½' >"$tmp/no.txt"
printf 'x\302\240y\342\200\213z\n' >"$tmp/sp.txt"
printf '\343\200\200\342\200\250\302\205\341\232\200\n\357\273\277\342\200\213\n' >"$tmp/sp2.txt"
printf 'ab\302\240cd\343\200\200ef\n' >"$tmp/sp3.txt"
printf '৫ \302\240x7\n' >"$tmp/ds.txt"
printf '\377৫\n' >"$tmp/invd.txt"
printf '%s\n' '5৫' '৫' >"$tmp/scoped.txt"
printf 'needle৫\nneedle\302\240dog\n' >"$tmp/cand.txt"
awk 'BEGIN { print "needle7";
    s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<270000;i++) print s; print "needle9" }' >"$tmp/big.txt"
awk 'BEGIN { print "start";
    s=""; for (i=0;i<63;i++) s=s "x";
    for (i=0;i<12000;i++) print s; print "end";
    for (i=0;i<258000;i++) print s }' >"$tmp/bigspan.txt"
for f in c.txt lone.txt scripts.txt scripts2.txt neigh.txt d.txt sp.txt sp2.txt sp3.txt ds.txt invd.txt scoped.txt cand.txt big.txt bigspan.txt; do
    if [ ! -s "$tmp/$f" ]; then
        echo "FAIL verify_step13: fixture missing/empty: $f" >&2
        echo "VERIFY STEP13 0/1"; exit 1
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
        echo "PASS verify_step13/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step13/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat "$tmp/exp"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

check version 0 'pirbaba-ripgrep 0.15.1 (0.13.1 re-pin)\n' --version

# --- A: word table expansion --------------------------------
check word_scripts 0 'scripts.txt:1:Հայերեն\nscripts.txt:2:ქართული\nscripts.txt:3:አማርኛ\nscripts.txt:4:ᠮᠣᠩᠭᠣᠯ\nscripts.txt:5:မြန်မာ\nscripts.txt:6:ខ្មែរ\nscripts.txt:7:ລາວ\nscripts.txt:8:සිංහල\nscripts.txt:9:മലയാളം\n' -H -n -o '\w+' scripts.txt
check word_scripts2 0 'scripts2.txt:1:བོད\nscripts2.txt:2:தமிழ்\nscripts2.txt:2:తెలుగు\nscripts2.txt:2:ಕನ್ನಡ\nscripts2.txt:2:ਪੰਜਾਬੀ\nscripts2.txt:2:ગુજરાતી\nscripts2.txt:2:ଓଡ଼ିଆ\nscripts2.txt:3:tiếng\nscripts2.txt:3:ἄλφα\nscripts2.txt:4:𝐀𝐛𝟏𐐨𞤀\nscripts2.txt:5:Ⓐⓐ\nscripts2.txt:5:x\n' -H -n -o '\w+' scripts2.txt
check word_neighbour_arm 0 'neigh.txt:3:cat\n' -H -n -w cat neigh.txt

# --- B: \d \s unicode ---------------------------------------
check digit_spans 0 'd.txt:1:৫\nd.txt:1:7\nd.txt:2:৫৫৫\nd.txt:3:５𝟏\n' -H -n -o '\d+' d.txt
check digit_no_not_nd 1 '' -H -n '\d' no.txt
check digit_anchor 0 'd.txt:2:৫৫৫\nd.txt:3:５𝟏\n' -H -n '^\d+$' d.txt
check space_nbsp_only 0 'sp.txt:1:\302\240\n' -H -n -o '\s' sp.txt
check space_anchor 0 'sp2.txt:1:\343\200\200\342\200\250\302\205\341\232\200\n' -H -n '^\s+$' sp2.txt
check nonspace_spans 0 'sp3.txt:1:ab\nsp3.txt:1:cd\nsp3.txt:1:ef\n' -H -n -o '\S+' sp3.txt
check nondigit_spans 0 'd.txt:1:a\nd.txt:1:b\n' -H -n -o '\D+' d.txt
check class_digit_space 0 'ds.txt:1:৫ \302\240\nds.txt:1:7\n' -H -n -o '[\d\s]+' ds.txt
check neg_digit_class 0 'd.txt:1:a\nd.txt:1:b\n' -H -n -o '[^\d]+' d.txt
check invalid_nondigit 1 '' -H -n '[\D]' invd.txt
check invalid_neg_digit 1 '' -H -n '[^\d]' invd.txt
check no_unicode_digit 0 'd.txt:1:7\n' -H -n --no-unicode -o '\d+' d.txt
check no_unicode_nondigit 0 'scoped.txt:2:৫\n' -H -n --no-unicode '^\D+$' scoped.txt
check scoped_no_u_restore 0 'scoped.txt:1:5৫\n' -H -n '(?-u:\d)\d' scoped.txt
check bare_no_u 0 'scoped.txt:1:5৫\n' -H -n '(?-u)\d' scoped.txt
check no_unicode_inline_u 0 'scoped.txt:1:5৫\nscoped.txt:2:৫\n' -H -n --no-unicode '(?u)\d' scoped.txt
check candidate_digit 0 'cand.txt:1:needle৫\n' -H -n 'needle\d' cand.txt
check candidate_space 0 'cand.txt:2:needle\302\240dog\n' -H -n 'needle\s' cand.txt
check posix_digit_ascii 0 'scoped.txt:1:5৫\n' -H -n '[[:digit:]]' scoped.txt
check pcre2_digit_unicode 0 'd.txt:1:৫\nd.txt:1:7\nd.txt:2:৫৫৫\nd.txt:3:５𝟏\n' -H -n -P -o '\d+' d.txt

# --- C: PCRE2 ANYCRLF + always MULTILINE --------------------
check pcre2_crlf_dollar 0 'c.txt:1:cat\r\nc.txt:2:cat\nc.txt:3:cat\rdog\r\nc.txt:4:last cat\r\r\n' -H -n -P --crlf 'cat$' c.txt
check pcre2_crlf_bol 0 'lone.txt:1:cat\rdog\nlone.txt:3:dog\n' -H -n -P --crlf '^dog' lone.txt
check pcre2_crlf_dot_no 1 '' -H -n -P --crlf 'cat.dog' c.txt
check pcre2_crlf_nomulti 0 'c.txt:1:cat\r\nc.txt:2:cat\nc.txt:4:last cat\r\r\n' -H -n -P --crlf '(?-m)cat$' c.txt
check pcre2_plain_dot_cr 0 'c.txt:3:cat\rdog\r\n' -H -n -P 'cat.dog' c.txt
check pcre2_multi_crlf_dollar 0 'c.txt:1:cat\r\nc.txt:2:cat\nc.txt:3:cat\rdog\r\nc.txt:4:last cat\r\r\n' -H -n -U -P --crlf 'cat$' c.txt

# --- D: unbounded frontier streaming ------------------------
check stream_frontier_stats 0 '1 matches\n1 matched lines\n1 files searched\n698000 bytes searched\n' -U -q --stats 'needle[0-9]*' big.txt
check stream_frontier_output 0 'big.txt:1:needle7\nbig.txt:270002:needle9\n' -H -n -U 'needle[0-9]*' big.txt
check stream_frontier_span 0 'bigspan.txt:1\n' -U --count-matches '(?s)start.*end' bigspan.txt
check stream_lookaround_frontier 0 '1 matches\n1 matched lines\n1 files searched\n698000 bytes searched\n' -U -P -q --stats 'needle(?=[0-9])' big.txt

total=$((pass + fail))
echo "VERIFY STEP13 $pass/$total"
[ "$fail" -eq 0 ]
