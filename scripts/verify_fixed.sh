#!/bin/sh
# verify_fixed.sh -- Step 6 fixed-strings verification.
#
# Pins -F/--fixed-strings as pure literal search, distinct from
# the -F rows already in verify_word.sh (-w/-x), verify_multiline.sh
# (newline span), verify_unicode.sh (case folding) and rg_diff.sh:
# every regex metacharacter matches itself (. * + ? ( ) [ ] { }
# | ^ $ \), backslash sequences are two literal bytes (\d \b \n,
# a lone trailing \), patterns that are invalid regexes are fine
# ([ ( a{2,1} (?P<x>a)), and inline-flag text is literal. Also:
# --no-fixed-strings toggling (last wins, both orders), case
# composition (-i/-S/-s last-wins under -F), multiple -e span
# choice (leftmost, then pattern order -- -e foo -e foobar yields
# foo, reversed yields foobar; duplicates collapse; an empty -e
# wins every position), -f pattern files (blank line = empty
# pattern matching all lines, no trailing newline needed, CRLF
# pattern lines have the \r stripped, -e and -f combine), empty
# pattern (-o enumerates len+1 positions per line), non-overlapping
# -o/--count-matches (aa in aaaa = 2, ana in banana = 1), literal
# spaces/tabs, leading-dash patterns via -- and -e, and composition
# with -o/-c/--count-matches/-v/-l/--files-without-match/-m/-C/
# --column/-b/-r ($0 is the literal, $1 is empty)/-q/stdin.
# --fixed-strings=true and --fixed-string are exit 2.
# Expected stdout is hardcoded, byte-exact (cross-checked against
# rg 14.1.0); no rg is needed at run time. Known standing
# divergences this exposes: --no-fixed-strings is missing
# (docs/step4/FLAG_AUDIT.md), multi-pattern span choice was modelled
# leftmost-longest (src/st3_fixed_multi.prr), and CRLF pattern-file
# stripping / empty-pattern -o enumeration are unpinned in the
# binary -- those cases will FAIL until fixed; that is the point
# of pinning rg's bytes.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_fixed.sh
#   sh scripts/verify_fixed.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# RIPGREP_CONFIG_PATH is unset. Exit 0 = all passed, 1 = any
# failed or binary missing, 2 = usage error. Last line is always:
#   VERIFY FIXED <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_fixed.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_fixed: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_fixed.sh [PRG]" >&2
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
            echo "FAIL verify_fixed: PRG binary not executable: $PRG" >&2
            echo "VERIFY FIXED 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_fixed: PRG binary not found: $PRG" >&2
            echo "VERIFY FIXED 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-fixed.XXXXXX") || {
    echo "FAIL verify_fixed: cannot create temp dir" >&2
    echo "VERIFY FIXED 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_fixed: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY FIXED 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# meta.txt: one literal-metachar line per construct, each paired
# with the line the regex reading would have matched instead.
printf '%s\n' \
    'a.c' 'abc' 'axc' 'a*c' 'aac' 'a+c' 'ac' 'a?c' 'c' \
    '(a|b)' 'a' 'b' '[0-9]' '7' 'a{2}' 'aa' '^a$' 'a$' '^a' \
    'a|b' 'a.b a.b' '(?s)a' 'a\' '[' '(' '*' 'a{2,1}' \
    '(?P<x>a)' '\d+' '123' '\bcat\b' 'cat' '\n' \
    >"$tmp/meta.txt"
printf 'abc\na.c\naxc\n' >"$tmp/tog.txt"
printf 'ABC\nabc\nAbc\naBc\n' >"$tmp/case.txt"
printf '%s\n' 'foobar' 'foo' 'barfoo' 'cat dog cat' 'banana' \
    'aaaa' 'aa aa' 'dogcat' >"$tmp/multi.txt"
printf 'foobar\n' >"$tmp/one.txt"
printf 'cat\n\n!!!\n' >"$tmp/empty.txt"
printf 'xx a.c yy a.c\n' >"$tmp/rep.txt"
printf 'a b\na  b\n a b \na\tb\nab\n' >"$tmp/sp.txt"
printf '%s\n' '-foo' 'x-foo' '--foo' '-a.c' '-abc' >"$tmp/dash.txt"
printf 'foo\nbar\nbaz\n\n' >"$tmp/pf.txt"
printf 'a.c\n^a$\n' >"$tmp/pats.txt"
printf 'foo\n\nbar\n' >"$tmp/pats_blank.txt"
printf 'foo\nbar' >"$tmp/pats_noeol.txt"
printf 'foo\r\nbar\r\n' >"$tmp/pats_crlf.txt"
printf 'foo\nfoo\n' >"$tmp/pats_dup.txt"
for f in meta.txt tog.txt case.txt multi.txt one.txt empty.txt \
         rep.txt sp.txt dash.txt pf.txt pats.txt pats_blank.txt \
         pats_noeol.txt pats_crlf.txt pats_dup.txt; do
    if [ ! -s "$tmp/$f" ]; then
        echo "FAIL verify_fixed: corpus fixture missing/empty: $f" >&2
        echo "VERIFY FIXED 0/1"
        exit 1
    fi
done
cd "$tmp" || {
    echo "FAIL verify_fixed: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY FIXED 0/1"
    exit 1
}

pass=0
fail=0

# check <name> <want-exit> <expected-stdout> <args...>
# Expected uses \n/\r/\t escapes; byte-exact, stderr must be empty.
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_fixed/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_fixed/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat "$tmp/exp"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

# check_stdin <name> <want-exit> <expected> <input> <args...>
check_stdin() {
    _name=$1; _want=$2; _exp=$3; _in=$4; shift 4
    printf '%b' "$_exp" >"$tmp/exp"
    printf '%b' "$_in" | "$PRG" "$@" >"$tmp/out" 2>"$tmp/err"
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_fixed/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_fixed/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat "$tmp/exp"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

# check_err <name> <args...>: exit 2, empty stdout, stderr free.
check_err() {
    _name=$1; shift
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        echo "PASS verify_fixed/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_fixed/$_name: exit $_code (want 2)"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

TAB=$(printf '\t')
ALLCASE='case.txt:1:ABC\ncase.txt:2:abc\ncase.txt:3:Abc\ncase.txt:4:aBc\n'

# --- metacharacters match themselves --------------------------------
check dot_literal       0 'meta.txt:1:a.c\n' -H -n -F 'a.c' meta.txt
check star_literal      0 'meta.txt:4:a*c\n' -H -n -F 'a*c' meta.txt
check plus_literal      0 'meta.txt:6:a+c\n' -H -n -F 'a+c' meta.txt
check quest_literal     0 'meta.txt:8:a?c\n' -H -n -F 'a?c' meta.txt
check group_alt_literal 0 'meta.txt:10:(a|b)\n' -H -n -F '(a|b)' meta.txt
check class_literal     0 'meta.txt:13:[0-9]\n' -H -n -F '[0-9]' meta.txt
check counted_literal   0 'meta.txt:15:a{2}\n' -H -n -F 'a{2}' meta.txt
check anchors_literal   0 'meta.txt:17:^a$\n' -H -n -F '^a$' meta.txt
check anchor_start_lit  0 'meta.txt:17:^a$\nmeta.txt:19:^a\n' -H -n -F '^a' meta.txt
check anchor_end_lit    0 'meta.txt:17:^a$\nmeta.txt:18:a$\n' -H -n -F 'a$' meta.txt
check alt_literal       0 'meta.txt:10:(a|b)\nmeta.txt:20:a|b\n' -H -n -F 'a|b' meta.txt
check inline_flag_lit   0 'meta.txt:22:(?s)a\n' -H -n -F '(?s)a' meta.txt
check named_group_lit   0 'meta.txt:28:(?P<x>a)\n' -H -n -F '(?P<x>a)' meta.txt
check long_flag         0 'meta.txt:1:a.c\n' -H -n --fixed-strings 'a.c' meta.txt
check cluster_fn        0 'meta.txt:1:a.c\n' -H -Fn 'a.c' meta.txt
check cluster_nf        0 'meta.txt:1:a.c\n' -H -nF 'a.c' meta.txt
check no_match          1 '' -H -n -F 'a..c' meta.txt
check longer_than_line  1 '' -H -n -F 'a.cdefghij' meta.txt

# --- backslashes are literal bytes; invalid regexes are fine --------
check backslash_d       0 'meta.txt:29:\\d+\n' -H -n -F '\d+' meta.txt
check backslash_b       0 'meta.txt:31:\\bcat\\b\n' -H -n -F '\bcat\b' meta.txt
check backslash_n       0 'meta.txt:33:\\n\n' -H -n -F '\n' meta.txt
check trailing_backslash 0 'meta.txt:23:a\\\n' -H -n -F 'a\' meta.txt
check lone_backslash    0 'meta.txt:23:a\\\nmeta.txt:29:\\d+\nmeta.txt:31:\\bcat\\b\nmeta.txt:33:\\n\n' -H -n -F '\' meta.txt
check invalid_bracket   0 'meta.txt:13:[0-9]\nmeta.txt:24:[\n' -H -n -F '[' meta.txt
check invalid_paren     0 'meta.txt:10:(a|b)\nmeta.txt:22:(?s)a\nmeta.txt:25:(\nmeta.txt:28:(?P<x>a)\n' -H -n -F '(' meta.txt
check invalid_star      0 'meta.txt:4:a*c\nmeta.txt:26:*\n' -H -n -F '*' meta.txt
check invalid_counted   0 'meta.txt:27:a{2,1}\n' -H -n -F 'a{2,1}' meta.txt

# --- --no-fixed-strings toggling, last wins --------------------------
check toggle_off_regex  0 'tog.txt:1:abc\ntog.txt:2:a.c\ntog.txt:3:axc\n' -H -n -F --no-fixed-strings 'a.c' tog.txt
check toggle_on_literal 0 'tog.txt:2:a.c\n' -H -n --no-fixed-strings -F 'a.c' tog.txt
check toggle_off_on     0 'tog.txt:2:a.c\n' -H -n -F --no-fixed-strings --fixed-strings 'a.c' tog.txt
check toggle_never_on   0 'tog.txt:1:abc\ntog.txt:2:a.c\ntog.txt:3:axc\n' -H -n --no-fixed-strings 'a.c' tog.txt

# --- case composition under -F ---------------------------------------
check case_sensitive    0 'case.txt:2:abc\n' -H -n -F 'abc' case.txt
check case_ignore       0 "$ALLCASE" -H -n -F -i 'ABC' case.txt
check case_ignore_meta  0 'meta.txt:1:a.c\n' -H -n -F -i 'A.C' meta.txt
check case_smart_lower  0 "$ALLCASE" -H -n -F -S 'abc' case.txt
check case_smart_upper  0 'case.txt:3:Abc\n' -H -n -F -S 'Abc' case.txt
check case_i_then_s     0 'case.txt:2:abc\n' -H -n -F -i -s 'abc' case.txt
check case_s_then_i     0 "$ALLCASE" -H -n -F -s -i 'abc' case.txt

# --- multiple -e: leftmost, then pattern order -----------------------
check multi_order_short 0 'multi.txt:1:foo\nmulti.txt:2:foo\nmulti.txt:3:foo\n' -H -n -o -F -e foo -e foobar multi.txt
check multi_order_long  0 'multi.txt:1:foobar\nmulti.txt:2:foo\nmulti.txt:3:foo\n' -H -n -o -F -e foobar -e foo multi.txt
check multi_duplicate   0 'multi.txt:1:foo\nmulti.txt:2:foo\nmulti.txt:3:foo\n' -H -n -o -F -e foo -e foo multi.txt
check multi_position    0 'multi.txt:4:cat\nmulti.txt:4:dog\nmulti.txt:4:cat\nmulti.txt:8:dog\nmulti.txt:8:cat\n' -H -n -o -F -e dog -e cat multi.txt
check multi_lines       0 'multi.txt:1:foobar\nmulti.txt:2:foo\nmulti.txt:3:barfoo\n' -H -n -F -e foo -e foobar multi.txt
check multi_empty_wins  0 'one.txt:1:\none.txt:1:\none.txt:1:\none.txt:1:\none.txt:1:\none.txt:1:\none.txt:1:\n' -H -n -o -F -e '' -e foo one.txt

# --- -f pattern files --------------------------------------------------
check file_basic        0 'meta.txt:1:a.c\nmeta.txt:17:^a$\n' -H -n -F -f pats.txt meta.txt
check file_blank_line   0 'pf.txt:1:foo\npf.txt:2:bar\npf.txt:3:baz\npf.txt:4:\n' -H -n -F -f pats_blank.txt pf.txt
check file_no_eol       0 'pf.txt:1:foo\npf.txt:2:bar\n' -H -n -F -f pats_noeol.txt pf.txt
check file_crlf_stripped 0 'pf.txt:1:foo\npf.txt:2:bar\n' -H -n -F -f pats_crlf.txt pf.txt
check file_duplicate    0 'pf.txt:1:foo\n' -H -n -o -F -f pats_dup.txt pf.txt
check file_plus_e       0 'pf.txt:1:foo\npf.txt:2:bar\npf.txt:3:baz\n' -H -n -F -e baz -f pats_noeol.txt pf.txt
check_err err_file_missing -H -n -F -f nope.txt pf.txt

# --- empty pattern, overlap, counts ------------------------------------
check empty_all_lines   0 'empty.txt:1:cat\nempty.txt:2:\nempty.txt:3:!!!\n' -H -n -F '' empty.txt
check empty_only        0 'empty.txt:1:\nempty.txt:1:\nempty.txt:1:\nempty.txt:1:\nempty.txt:2:\nempty.txt:3:\nempty.txt:3:\nempty.txt:3:\nempty.txt:3:\n' -H -n -o -F '' empty.txt
check empty_count       0 'empty.txt:3\n' -H -n -c -F '' empty.txt
check empty_count_matches 0 'empty.txt:9\n' -H -n --count-matches -F '' empty.txt
check empty_invert_none 1 '' -H -n -v -F '' empty.txt
check overlap_aa        0 'multi.txt:6:aa\nmulti.txt:6:aa\nmulti.txt:7:aa\nmulti.txt:7:aa\n' -H -n -o -F 'aa' multi.txt
check overlap_ana       0 'multi.txt:5:ana\n' -H -n -o -F 'ana' multi.txt
check count_lines_aa    0 'multi.txt:2\n' -H -n -c -F 'aa' multi.txt
check count_matches_aa  0 'multi.txt:4\n' -H -n --count-matches -F 'aa' multi.txt
check count_dot         0 'rep.txt:1\n' -H -n -c -F 'a.c' rep.txt
check count_matches_dot 0 'rep.txt:2\n' -H -n --count-matches -F 'a.c' rep.txt

# --- spaces, tabs, leading dashes --------------------------------------
check space_literal     0 'sp.txt:1:a b\nsp.txt:3: a b \n' -H -n -F 'a b' sp.txt
check space_padded      0 'sp.txt:3: a b \n' -H -n -F ' a b ' sp.txt
check space_trailing    0 'sp.txt:3: a b \n' -H -n -F 'b ' sp.txt
check tab_literal       0 'sp.txt:4:a\tb\n' -H -n -F "a${TAB}b" sp.txt
check dash_after_dd     0 'dash.txt:1:-foo\ndash.txt:2:x-foo\ndash.txt:3:--foo\n' -H -n -F -- -foo dash.txt
check dash_via_e        0 'dash.txt:1:-foo\ndash.txt:2:x-foo\ndash.txt:3:--foo\n' -H -n -F -e -foo dash.txt
check dash_double_via_e 0 'dash.txt:3:--foo\n' -H -n -F -e --foo dash.txt
check dash_meta_via_e   0 'dash.txt:4:-a.c\n' -H -n -F -e -a.c dash.txt

# --- composition ---------------------------------------------------------
check only_meta         0 'meta.txt:10:(a|b)\n' -H -n -o -F '(a|b)' meta.txt
check only_repeated     0 'rep.txt:1:a.c\nrep.txt:1:a.c\n' -H -n -o -F 'a.c' rep.txt
check column_repeated   0 'rep.txt:1:4:a.c\nrep.txt:1:11:a.c\n' -H -n --column -o -F 'a.c' rep.txt
check byte_offset_rep   0 'rep.txt:1:3:a.c\nrep.txt:1:10:a.c\n' -H -n -b -o -F 'a.c' rep.txt
check invert            0 'tog.txt:1:abc\ntog.txt:3:axc\n' -H -n -v -F 'a.c' tog.txt
check files_with        0 'tog.txt\nmeta.txt\n' -H -n -j1 -l -F 'a.c' tog.txt meta.txt
check files_without     0 'case.txt\n' -H -n -j1 --files-without-match -F 'a.c' case.txt tog.txt
check max_count         0 'meta.txt:1:a.c\n' -H -n -m1 -F 'a' meta.txt
check context           0 'tog.txt-1-abc\ntog.txt:2:a.c\ntog.txt-3-axc\n' -H -n -C1 -F 'a.c' tog.txt
check replace_dollar0   0 'tog.txt:2:[a.c]$\n' -H -n -F -r '[$0]$$' 'a.c' tog.txt
check replace_no_group1 0 'tog.txt:2:<>\n' -H -n -F -r '<$1>' 'a.c' tog.txt
check quiet_match       0 '' -q -F 'a.c' tog.txt
check quiet_no_match    1 '' -q -F 'zzz' tog.txt
check_stdin stdin_literal 0 'a.c\n' 'abc\na.c\naxc\n' -F 'a.c'

# --- errors --------------------------------------------------------------
check_err err_eq_value    -H -n --fixed-strings=true 'a.c' tog.txt
check_err err_singular    -H -n --fixed-string 'a.c' tog.txt
check_err err_no_pattern  -H -n -F
check_err err_e_no_value  -H -n -F -e

total=$((pass + fail))
echo "VERIFY FIXED $pass/$total"
[ "$fail" -eq 0 ]
