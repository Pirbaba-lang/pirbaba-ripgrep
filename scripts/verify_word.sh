#!/bin/sh
# verify_word.sh -- Step 6 word/line regexp verification.
#
# Pins -w/--word-regexp as rg's half-boundary neighbour rule (not
# \b(?:pat)\b): a match counts iff the bytes flanking it are absent
# or non-word, whatever the match's own edge bytes are -- so
# -w -- -cat matches "-cat" not "x-cat", -w 'cat-' matches "cat-"
# not "cat-x", -w '!!!' matches "a !!! b" not "x!!!x", a shorter
# match satisfying the rule beats a longer one that does not
# (-o -w 'cat-?' / '-?cat'), and -w '' selects exactly the lines
# holding a non-word-flanked position. Pins -x/--line-regexp as
# ^(?:pat)$ (alternation, padding/case rejected, duplicates kept,
# -x '' = empty lines only), last-wins override between the two
# (-w -x/-wx = line, -x -w/-xw = word, long forms too), -F under
# both, and composition with -n/-o/-c/--count-matches/-v/-l/--files-without-match/-m/
# -i/-S/-e/-f/context/-r/--column/-b/stdin. No --no-word-regexp /
# --no-line-regexp / --word-regexp=true exists: exit 2.
# Expected stdout is hardcoded, byte-exact incl. \r (cross-checked
# against rg 14.1.0); no rg is needed at run time. Known standing
# divergences this exposes (docs/step2/parity-word-line.md): a
# \b-wrap regex -w, unconditional -x-wins override, empty-pattern
# shortcuts, ASCII-only word bytes (ecat/cate with accents), and
# unconditional trailing-\r stripping will FAIL their cases here
# until fixed; that is the point of pinning rg's bytes.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_word.sh
#   sh scripts/verify_word.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# RIPGREP_CONFIG_PATH is unset. Exit 0 = all passed, 1 = any
# failed or binary missing, 2 = usage error. Last line is always:
#   VERIFY WORD <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_word.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_word: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_word.sh [PRG]" >&2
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
            echo "FAIL verify_word: PRG binary not executable: $PRG" >&2
            echo "VERIFY WORD 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_word: PRG binary not found: $PRG" >&2
            echo "VERIFY WORD 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-word.XXXXXX") || {
    echo "FAIL verify_word: cannot create temp dir" >&2
    echo "VERIFY WORD 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_word: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY WORD 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# w.txt: neighbour-rule matrix. -w cat selects lines
# 1,2,6,7,8,10,11,12,13,14,15,34 (15 occurrences); -x cat line 1.
printf '%s\n' \
    'cat' 'a cat sat' 'concatenate' 'cat123' '_cat_' 'cat-cat' \
    '(cat)' 'cat.' 'CAT' 'cat cat' 'scat cat' '-cat' 'x-cat' \
    'cat-' 'cat-x' 'a !!! b' 'x!!!x' '!!!' 'dog!' 'xdog!' \
    'dog!x' 'dog' 'catdog' 'hello' ' hello' 'hello ' 'hello.' \
    'Hello' '' '123 45' 'a1 _x9' 'écat' 'caté' 'cat,dog;cat' \
    >"$tmp/w.txt"
printf 'cat\ncats\na cat\ndog\ncat\n' >"$tmp/s.txt"
printf 'cat-x\nx-cat\ncat-\n-cat\n' >"$tmp/t.txt"
printf 'cat\n!!!\n\n-cat\n cat \nx!!!x\n' >"$tmp/e.txt"
printf 'écat\ncaté\ncat\n' >"$tmp/u.txt"
printf 'cat\r\ncat\nlast cat\r' >"$tmp/c.txt"
printf 'cat\ndog\n' >"$tmp/p.txt"
for f in w.txt s.txt t.txt e.txt u.txt c.txt p.txt; do
    if [ ! -s "$tmp/$f" ]; then
        echo "FAIL verify_word: corpus fixture missing/empty: $f" >&2
        echo "VERIFY WORD 0/1"
        exit 1
    fi
done
cd "$tmp" || {
    echo "FAIL verify_word: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY WORD 0/1"
    exit 1
}

pass=0
fail=0

# check <name> <want-exit> <expected-stdout> <args...>
# Expected uses \n/\r escapes; byte-exact, stderr must be empty.
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_word/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_word/$_name: exit $_code (want $_want)"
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
        echo "PASS verify_word/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_word/$_name: exit $_code (want $_want)"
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
        echo "PASS verify_word/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_word/$_name: exit $_code (want 2)"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

WCAT='w.txt:1:cat\nw.txt:2:a cat sat\nw.txt:6:cat-cat\nw.txt:7:(cat)\nw.txt:8:cat.\nw.txt:10:cat cat\nw.txt:11:scat cat\nw.txt:12:-cat\nw.txt:13:x-cat\nw.txt:14:cat-\nw.txt:15:cat-x\nw.txt:34:cat,dog;cat\n'
SCAT_W='s.txt:1:cat\ns.txt:3:a cat\ns.txt:5:cat\n'
SCAT_X='s.txt:1:cat\ns.txt:5:cat\n'

# --- -w basics: neighbours, long form, clusters, modes -------------
check word_basic        0 "$WCAT" -H -n -w cat w.txt
check word_long_flag    0 "$SCAT_W" -H -n --word-regexp cat s.txt
check word_cluster_wn   0 "$SCAT_W" -H -wn cat s.txt
check word_cluster_nw   0 "$SCAT_W" -H -nw cat s.txt
check word_after_dashdash 0 "$SCAT_W" -H -n -w -- cat s.txt
check word_no_match     1 '' -H -n -w zebra w.txt
check word_only_matching 0 'w.txt:1:cat\nw.txt:2:cat\nw.txt:6:cat\nw.txt:6:cat\nw.txt:7:cat\nw.txt:8:cat\nw.txt:10:cat\nw.txt:10:cat\nw.txt:11:cat\nw.txt:12:cat\nw.txt:13:cat\nw.txt:14:cat\nw.txt:15:cat\nw.txt:34:cat\nw.txt:34:cat\n' -H -n -o -w cat w.txt
check word_count_lines  0 'w.txt:12\n' -H -n -c -w cat w.txt
check word_count_matches 0 'w.txt:15\n' -H -n --count-matches -w cat w.txt
check word_invert       0 's.txt:2:cats\ns.txt:4:dog\n' -H -n -v -w cat s.txt
check word_files_with   0 'w.txt\ns.txt\n' -H -n -j1 -l -w cat w.txt s.txt
check word_max_count    0 'w.txt:1:cat\n' -H -n -m1 -w cat w.txt
check word_context      0 's.txt:1:cat\ns.txt-2-cats\ns.txt:3:a cat\ns.txt-4-dog\ns.txt:5:cat\n' -H -n -C1 -w cat s.txt
check word_ignore_case  0 's.txt:1:cat\ns.txt:3:a cat\ns.txt:5:cat\n' -H -n -i -w CAT s.txt
check word_icase_upper_line 0 'w.txt:1:cat\nw.txt:2:a cat sat\nw.txt:6:cat-cat\nw.txt:7:(cat)\nw.txt:8:cat.\nw.txt:9:CAT\nw.txt:10:cat cat\nw.txt:11:scat cat\nw.txt:12:-cat\nw.txt:13:x-cat\nw.txt:14:cat-\nw.txt:15:cat-x\nw.txt:34:cat,dog;cat\n' -H -n -i -w CAT w.txt
check word_smart_lower  0 's.txt:1:cat\ns.txt:3:a cat\ns.txt:5:cat\n' -H -n -S -w cat s.txt
check word_smart_upper_no 1 '' -H -n -S -w Cat s.txt
check word_column       0 's.txt:1:1:cat\ns.txt:3:3:a cat\ns.txt:5:1:cat\n' -H -n --column -w cat s.txt
check word_byte_offset  0 's.txt:1:0:cat\ns.txt:3:9:a cat\ns.txt:5:19:cat\n' -H -n -b -w cat s.txt
check word_replace      0 's.txt:1:DOG\ns.txt:3:a DOG\ns.txt:5:DOG\n' -H -n -w -r DOG cat s.txt
check word_replace_capture 0 's.txt:1:[cat]\ns.txt:3:a [cat]\ns.txt:5:[cat]\n' -H -n -w -r '[$1]' '(cat)' s.txt
check_stdin word_stdin  0 'a cat\ncat\n' 'a cat\ncats\ncat\n' -w cat

# --- -w half-boundaries: non-word edges, alternation, spans --------
check word_edge_leading_dash 0 'w.txt:12:-cat\n' -H -n -w -- -cat w.txt
check word_edge_trailing_dash 0 'w.txt:14:cat-\n' -H -n -w 'cat-' w.txt
check word_edge_punct   0 'w.txt:16:a !!! b\nw.txt:18:!!!\n' -H -n -w '!!!' w.txt
check word_edge_alternation 0 'w.txt:19:dog!\n' -H -n -w 'dog!' w.txt
check word_alt_mixed_edges 0 'w.txt:1:cat\nw.txt:2:a cat sat\nw.txt:6:cat-cat\nw.txt:7:(cat)\nw.txt:8:cat.\nw.txt:10:cat cat\nw.txt:11:scat cat\nw.txt:12:-cat\nw.txt:13:x-cat\nw.txt:14:cat-\nw.txt:15:cat-x\nw.txt:19:dog!\nw.txt:34:cat,dog;cat\n' -H -n -w 'cat|dog!' w.txt
check word_span_shorter_end 0 't.txt:1:cat\nt.txt:2:cat\nt.txt:3:cat-\nt.txt:4:cat\n' -H -n -o -w 'cat-?' t.txt
check word_span_shorter_start 0 't.txt:1:cat\nt.txt:2:cat\nt.txt:3:cat\nt.txt:4:-cat\n' -H -n -o -w -- '-?cat' t.txt
check word_digits       0 'w.txt:30:123 45\n' -H -n -w '[0-9]+' w.txt
check word_digits_only  0 'w.txt:30:123\nw.txt:30:45\n' -H -n -o -w '[0-9]+' w.txt
check word_wordchars_only 0 's.txt:1:cat\ns.txt:2:cats\ns.txt:3:a\ns.txt:3:cat\ns.txt:4:dog\ns.txt:5:cat\n' -H -n -o -w '\w+' s.txt
check word_dot_pattern  0 "$WCAT" -H -n -w 'c.t' w.txt
check word_anchored_pat 0 'w.txt:1:cat\n' -H -n -w '^cat$' w.txt
check word_boundary_pat 0 "$WCAT" -H -n -w '\bcat\b' w.txt
check word_unicode_neighbours 0 'u.txt:3:cat\n' -H -n -w cat u.txt
check word_unicode_pattern_no 1 '' -H -n -w 'é' u.txt
# Step 11: --no-unicode byte mode -- e-acute bytes are non-word,
# so -w cat and \bcat\b both match next to it; (?-u) same inline.
check word_nouni_neighbours 0 'u.txt:1:écat\nu.txt:2:caté\nu.txt:3:cat\n' -H -n --no-unicode -w cat u.txt
check word_nouni_boundary 0 'u.txt:1:écat\nu.txt:2:caté\nu.txt:3:cat\n' -H -n --no-unicode '\bcat\b' u.txt
check word_inline_nouni 0 'u.txt:1:écat\nu.txt:2:caté\nu.txt:3:cat\n' -H -n '(?-u)\bcat\b' u.txt
check word_nouni_word_class 0 'u.txt:3:cat\n' -H -n --no-unicode '^\w+$' u.txt

# --- -x basics: whole line, alternation, modes ---------------------
check line_basic        0 'w.txt:1:cat\n' -H -n -x cat w.txt
check line_long_flag    0 "$SCAT_X" -H -n --line-regexp cat s.txt
check line_cluster_xn   0 "$SCAT_X" -H -xn cat s.txt
check line_padding_no   0 'w.txt:24:hello\n' -H -n -x hello w.txt
check line_case_no      1 '' -H -n -x Hello s.txt
check line_ignore_case  0 'w.txt:24:hello\nw.txt:28:Hello\n' -H -n -i -x hello w.txt
check line_alternation  0 'w.txt:1:cat\nw.txt:19:dog!\n' -H -n -x 'cat|dog!' w.txt
check line_alt_longer   0 'w.txt:1:cat\nw.txt:23:catdog\n' -H -n -x 'cat|catdog' w.txt
check line_alt_only     0 'w.txt:1:cat\nw.txt:23:catdog\n' -H -n -o -x 'cat|catdog' w.txt
check line_only_matching 0 "$SCAT_X" -H -n -o -x cat s.txt
check line_count        0 's.txt:2\n' -H -n -c -x cat s.txt
check line_invert       0 's.txt:2:cats\ns.txt:3:a cat\ns.txt:4:dog\n' -H -n -v -x cat s.txt
check line_files_without 0 't.txt\n' -H -n --files-without-match -x cat t.txt
check line_max_count    0 "$SCAT_X" -H -n -m2 -x cat s.txt
check line_context_after 0 's.txt:1:cat\ns.txt-2-cats\n--\ns.txt:5:cat\n' -H -n -A1 -x cat s.txt
check line_replace      0 's.txt:1:DOG\ns.txt:5:DOG\n' -H -n -x -r DOG cat s.txt
check line_digits_no    1 '' -H -n -x '[0-9]+' w.txt
check line_digits_space 0 'w.txt:30:123 45\n' -H -n -x '123 45' w.txt
check line_anchored_pat 0 'w.txt:1:cat\n' -H -n -x '^cat$' w.txt
check_stdin line_stdin  0 'cat\n' 'a cat\ncat\n' -x cat

# --- override: last of -w/-x wins, clusters and long forms ---------
check override_w_then_x 0 "$SCAT_X" -H -n -w -x cat s.txt
check override_x_then_w 0 "$SCAT_W" -H -n -x -w cat s.txt
check override_cluster_wx 0 "$SCAT_X" -H -n -wx cat s.txt
check override_cluster_xw 0 "$SCAT_W" -H -n -xw cat s.txt
check override_long_xw  0 "$SCAT_W" -H -n --line-regexp --word-regexp cat s.txt
check override_long_wx  0 "$SCAT_X" -H -n --word-regexp --line-regexp cat s.txt
check override_fixed_xw 0 "$SCAT_W" -H -n -F -x -w cat s.txt

# --- -F under both, multiple patterns ------------------------------
check fixed_word        0 "$WCAT" -H -n -F -w cat w.txt
check fixed_word_edge_dash 0 'w.txt:12:-cat\n' -H -n -F -w -- -cat w.txt
check fixed_word_edge_trail 0 'w.txt:14:cat-\n' -H -n -F -w 'cat-' w.txt
check fixed_word_punct  0 'w.txt:16:a !!! b\nw.txt:18:!!!\n' -H -n -F -w '!!!' w.txt
check fixed_line        0 "$SCAT_X" -H -n -F -x cat s.txt
check fixed_line_dot    0 'w.txt:8:cat.\n' -H -n -F -x 'cat.' w.txt
check multi_e_word      0 's.txt:1:cat\ns.txt:3:a cat\ns.txt:4:dog\ns.txt:5:cat\n' -H -n -w -e cat -e dog s.txt
check multi_e_line      0 's.txt:1:cat\ns.txt:4:dog\ns.txt:5:cat\n' -H -n -x -e cat -e dog s.txt
check multi_e_dash_pat  0 'w.txt:12:-cat\n' -H -n -w -e -cat w.txt
check pattern_file_word 0 's.txt:1:cat\ns.txt:3:a cat\ns.txt:4:dog\ns.txt:5:cat\n' -H -n -w -f p.txt s.txt
check pattern_file_line 0 's.txt:1:cat\ns.txt:4:dog\ns.txt:5:cat\n' -H -n -x -f p.txt s.txt

# --- empty pattern ---------------------------------------------------
check empty_word        0 'e.txt:2:!!!\ne.txt:3:\ne.txt:4:-cat\ne.txt:5: cat \ne.txt:6:x!!!x\n' -H -n -w '' e.txt
check empty_line        0 'e.txt:3:\n' -H -n -x '' e.txt
check empty_fixed_word  0 'e.txt:2:!!!\ne.txt:3:\ne.txt:4:-cat\ne.txt:5: cat \ne.txt:6:x!!!x\n' -H -n -F -w '' e.txt
check empty_fixed_line  0 'e.txt:3:\n' -H -n -F -x '' e.txt
check empty_word_only   0 'e.txt:2:\ne.txt:2:\ne.txt:2:\ne.txt:2:\ne.txt:3:\ne.txt:4:\ne.txt:5:\ne.txt:5:\ne.txt:6:\ne.txt:6:\n' -H -n -o -w '' e.txt
check empty_line_only   0 'e.txt:3:\n' -H -n -o -x '' e.txt
check empty_word_count  0 'e.txt:5\n' -H -n -c -w '' e.txt

# --- CRLF: \r is part of the line unless --crlf ----------------------
check crlf_line_plain   0 'c.txt:2:cat\n' -H -n -x cat c.txt
check crlf_line_backslash_r 0 'c.txt:1:cat\r\n' -H -n -x 'cat\r' c.txt
check crlf_line_crlf    0 'c.txt:1:cat\r\nc.txt:2:cat\n' -H -n -x --crlf cat c.txt
check crlf_word_plain   0 'c.txt:1:cat\r\nc.txt:2:cat\nc.txt:3:last cat\r\n' -H -n -w cat c.txt
check crlf_word_crlf    0 'c.txt:1:cat\r\nc.txt:2:cat\nc.txt:3:last cat\r\r\n' -H -n -w --crlf cat c.txt

# --- errors: no negation, no =value, bad pattern ---------------------
check_err err_no_word_regexp  -H -n --no-word-regexp cat s.txt
check_err err_no_line_regexp  -H -n --no-line-regexp cat s.txt
check_err err_word_eq_value   -H -n --word-regexp=true cat s.txt
check_err err_line_eq_value   -H -n --line-regexp=true cat s.txt
check_err err_word_bad_regex  -H -n -w '[' s.txt
check_err err_line_bad_regex  -H -n -x '(' s.txt

total=$((pass + fail))
echo "VERIFY WORD $pass/$total"
[ "$fail" -eq 0 ]
