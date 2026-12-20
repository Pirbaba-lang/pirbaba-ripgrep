#!/bin/sh
# verify_smartcase.sh -- Step 6 smart-case verification:
# -S/--smart-case decision, -s/-i/-S precedence, and the
# folding it resolves to. Distinct from rg_diff.sh (two -S
# rows), verify_word.sh / verify_only.sh (a -S row each) and
# verify_config.sh (config precedence): here the focus is
# *what makes the decision flip*. No rg at run time;
# expected stdout is hardcoded byte-exact, pinning rg
# 14.1.0 semantics as probed in docs/step2-analysis/
# rg-case.md.
#
# Pinned contract: case is one tri-state mode, last case
# flag wins (bundles apply left-to-right, repeats harmless,
# no --no-*-case negation, no =value). Smart resolves once,
# from the whole pattern set: insensitive iff the parsed
# pattern contains at least one literal and no literal is
# Unicode-uppercase. Literals are AST literals: class
# contents count even when negated ([^a] insensitive,
# [^A] sensitive), range endpoints count, decoded escapes
# count (\x68ello insensitive, \x48ello sensitive), while
# class/assertion escapes do not poison (foo\W, hell\pL
# stay insensitive) and neither do inline-flag names or
# (?x) comments. One uppercase literal poisons every
# alternative and every -e/-f pattern (union decision);
# -F decides on the literal text. Inline (?i)/(?-i) beat
# the resolved mode inside their scope only. Resolved
# insensitive matching is Unicode simple folding: é/É,
# σ/Σ/ς, k/K/U+212A, ß/U+1E9E fold; i does not fold to
# U+0130/U+0131 and ß never expands to ss. Output keeps
# original case. Any remaining subset divergence (raw-byte
# decision scan, ASCII/Latin-1-only folding, unscoped
# inline flags) FAILS its cases here by design.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_smartcase.sh
#   sh scripts/verify_smartcase.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses
# PATH. RIPGREP_CONFIG_PATH is unset. Exit 0 = all passed,
# 1 = any failed or binary missing, 2 = usage error.
# Last line is always:
#   VERIFY SMARTCASE <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_smartcase.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_smartcase: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_smartcase.sh [PRG]" >&2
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
            echo "FAIL verify_smartcase: PRG binary not executable: $PRG" >&2
            echo "VERIFY SMARTCASE 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_smartcase: PRG binary not found: $PRG" >&2
            echo "VERIFY SMARTCASE 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-smartcase.XXXXXX") || {
    echo "FAIL verify_smartcase: cannot create temp dir" >&2
    echo "VERIFY SMARTCASE 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_smartcase: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY SMARTCASE 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

printf '%s\n' hello Hello HELLO 'foo!' 'FOO!' 'Foo!' \
    bar Bar BAR zebra >"$tmp/a.txt"
printf '%s\n' a A b B 1 '!' >"$tmp/b.txt"
printf '%s\n' 'émile' 'Émile' 'ÉMILE' >"$tmp/c.txt"
printf '%s\n' 'a.c' 'A.C' 'A.c' abc >"$tmp/f.txt"
# u.txt: é É σ Σ ς k K U+212A i I U+0130 U+0131 ß U+1E9E
printf '%s\n' 'é' 'É' 'σ' 'Σ' 'ς' k K 'K' i I 'İ' 'ı' 'ß' 'ẞ' \
    >"$tmp/u.txt"
printf 'hello\nfoo\n' >"$tmp/p_lower.txt"
printf 'hello\nFOO\n' >"$tmp/p_poison.txt"
printf 'Hello\nbar\n' >"$tmp/p_upper.txt"
for f in a.txt b.txt c.txt f.txt u.txt \
         p_lower.txt p_poison.txt p_upper.txt; do
    if [ ! -s "$tmp/$f" ]; then
        echo "FAIL verify_smartcase: corpus fixture missing/empty: $f" >&2
        echo "VERIFY SMARTCASE 0/1"
        exit 1
    fi
done
cd "$tmp" || {
    echo "FAIL verify_smartcase: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY SMARTCASE 0/1"
    exit 1
}

pass=0
fail=0

# check <name> <want-exit> <expected-stdout> <args...>
# Expected uses \n escapes; byte-exact, stderr must be empty.
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_smartcase/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_smartcase/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat -v "$tmp/exp"
        echo "--- actual stdout ---"; cat -v "$tmp/out"
        echo "--- actual stderr ---"; cat -v "$tmp/err"
        fail=$((fail + 1))
    fi
}

check_stdin() {
    _name=$1; _want=$2; _exp=$3; _in=$4; shift 4
    printf '%b' "$_exp" >"$tmp/exp"
    printf '%b' "$_in" | "$PRG" "$@" >"$tmp/out" 2>"$tmp/err"
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_smartcase/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_smartcase/$_name: exit $_code (want $_want)"
        echo "--- expected stdout ---"; cat -v "$tmp/exp"
        echo "--- actual stdout ---"; cat -v "$tmp/out"
        echo "--- actual stderr ---"; cat -v "$tmp/err"
        fail=$((fail + 1))
    fi
}

# check_err <name> <args...>: exit 2, empty stdout, stderr free.
check_err() {
    _name=$1; shift
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        echo "PASS verify_smartcase/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_smartcase/$_name: exit $_code (want 2)"
        echo "--- actual stdout ---"; cat -v "$tmp/out"
        echo "--- actual stderr ---"; cat -v "$tmp/err"
        fail=$((fail + 1))
    fi
}

H1='a.txt:1:hello\n'
H2='a.txt:2:Hello\n'
H3='a.txt:1:hello\na.txt:2:Hello\na.txt:3:HELLO\n'
FOO3='a.txt:4:foo!\na.txt:5:FOO!\na.txt:6:Foo!\n'
BAR3='a.txt:7:bar\na.txt:8:Bar\na.txt:9:BAR\n'

# --- tri-state precedence: last case flag wins -------------------
check default_sensitive   0 "$H1" -H -n hello a.txt
check ignore_case         0 "$H3" -H -n -i Hello a.txt
check case_sensitive      0 "$H1" -H -n -s hello a.txt
check case_sensitive_long 0 "$H1" -H -n --case-sensitive hello a.txt
check smart_lower         0 "$H3" -H -n -S hello a.txt
check smart_long          0 "$H3" -H -n --smart-case hello a.txt
check smart_upper         0 "$H2" -H -n -S Hello a.txt
check smart_all_upper     0 'a.txt:3:HELLO\n' -H -n -S HELLO a.txt
check prec_i_then_smart   0 "$H2" -H -n -i -S Hello a.txt
check prec_smart_then_i   0 "$H3" -H -n -S -i Hello a.txt
check prec_s_then_smart   0 "$H3" -H -n -s -S hello a.txt
check prec_smart_then_s   0 "$H1" -H -n -S -s hello a.txt
check prec_i_then_s       0 "$H1" -H -n -i -s hello a.txt
check prec_s_then_i       0 "$H3" -H -n -s -i Hello a.txt
check prec_long_i_smart   0 "$H2" -H -n --ignore-case --smart-case Hello a.txt
check prec_long_smart_s   0 "$H1" -H -n --smart-case --case-sensitive hello a.txt
check bundle_iS           0 "$H2" -H -n -iS Hello a.txt
check bundle_Si           0 "$H3" -H -n -Si Hello a.txt
check bundle_is           0 "$H1" -H -n -is hello a.txt
check bundle_si           0 "$H3" -H -n -si Hello a.txt
check bundle_sS           0 "$H3" -H -n -sS hello a.txt
check bundle_Ss           0 "$H1" -H -n -Ss hello a.txt
check bundle_Sn           0 "$H3" -H -Sn hello a.txt
check bundle_nS           0 "$H3" -H -nS hello a.txt
check repeat_SS           0 "$H3" -H -n -SS hello a.txt
check repeat_ii_still_regex 0 "$H3" -H -n -ii 'h.llo' a.txt
check smart_no_match      1 '' -H -n -S Zebra a.txt

# --- decision: alternation / class literals poison as a unit -----
check alt_lower_insensitive 0 "$H3$FOO3" -H -n -S 'hello|foo' a.txt
check alt_upper_poisons   0 'a.txt:1:hello\na.txt:5:FOO!\n' -H -n -S 'hello|FOO' a.txt
check alt_mixed_poisons   0 'a.txt:2:Hello\na.txt:4:foo!\n' -H -n -S 'Hello|foo' a.txt
check class_lower_range   0 'a.txt:hello\na.txt:Hello\na.txt:HELLO\na.txt:foo\na.txt:FOO\na.txt:Foo\na.txt:bar\na.txt:Bar\na.txt:BAR\na.txt:zebra\n' -H -o -S '[a-z]+' a.txt
check class_upper_range   0 'b.txt:2:A\nb.txt:4:B\n' -H -n -S '[A-Z]' b.txt
check class_lower_single  0 'b.txt:1:a\nb.txt:2:A\n' -H -n -S '[a]' b.txt
check class_upper_single  0 'b.txt:2:A\n' -H -n -S '[A]' b.txt
check class_neg_lower     0 'b.txt:3:b\nb.txt:4:B\nb.txt:5:1\nb.txt:6:!\n' -H -n -S '[^a]' b.txt
check class_neg_upper     0 'b.txt:1:a\nb.txt:3:b\nb.txt:4:B\nb.txt:5:1\nb.txt:6:!\n' -H -n -S '[^A]' b.txt
check class_head_lower    0 "$H3" -H -n -S '[h]ello' a.txt
check class_head_upper    0 "$H2" -H -n -S '[H]ello' a.txt
check class_mid_lower     0 "$H3" -H -n -S 'h[e]llo' a.txt
check class_mid_upper_no  1 '' -H -n -S 'h[E]llo' a.txt
check class_range_lower   0 "$BAR3" -H -n -S '[a-c]ar' a.txt
check class_range_upper   0 'a.txt:8:Bar\n' -H -n -S '[A-C]ar' a.txt
check class_posix_lower   0 "$H3" -H -n -S '[[:lower:]]ello' a.txt
check class_posix_upper   0 'a.txt:3:HELLO\n' -H -n -S '[[:upper:]]ELLO' a.txt

# --- decision: escapes decoded, class escapes do not poison ------
check escape_hex_lower    0 "$H3" -H -n -S '\x68ello' a.txt
check escape_hex_upper    0 "$H2" -H -n -S '\x48ello' a.txt
check escape_hex_brace_upper 0 "$H2" -H -n -S '\x{48}ello' a.txt
check escape_nonword_no_poison 0 "$FOO3" -H -n -S 'foo\W' a.txt
check escape_nonspace_no_poison 0 "$FOO3" -H -n -S 'foo\S' a.txt
check escape_nondigit_no_poison 0 "$FOO3" -H -n -S 'foo\D' a.txt
check escape_unicode_class_no_poison 0 "$H3" -H -n -S 'hell\pL' a.txt
check escape_literal_punct_lower 0 "$FOO3" -H -n -S 'foo\!' a.txt
check escape_literal_punct_upper 0 'a.txt:6:Foo!\n' -H -n -S 'Foo\!' a.txt
check anchor_lower        0 "$H3" -H -n -S '^hello$' a.txt
check anchor_upper        0 "$H2" -H -n -S '^Hello$' a.txt
check boundary_lower      0 "$H3" -H -n -S '\bhello\b' a.txt
check no_literal_digits   0 'b.txt:5:1\n' -H -n -S '\d+' b.txt
check no_literal_word     0 'b.txt:1:a\nb.txt:2:A\nb.txt:3:b\nb.txt:4:B\nb.txt:5:1\n' -H -n -S '\w+' b.txt
check digit_literal       0 'b.txt:5:1\n' -H -n -S '1' b.txt
check empty_pattern       0 'b.txt:1:a\nb.txt:2:A\nb.txt:3:b\nb.txt:4:B\nb.txt:5:1\nb.txt:6:!\n' -H -n -S '' b.txt

# --- inline flags beat the resolved mode, scoped ------------------
check inline_i_beats_smart_upper 0 "$H3" -H -n -S '(?i)Hello' a.txt
check inline_no_i_beats_smart_lower 0 "$H1" -H -n -S '(?-i)hello' a.txt
check inline_scoped_i     0 'a.txt:1:hello\na.txt:2:Hello\n' -H -n -S '(?i:HEL)lo' a.txt
check inline_i_then_no_i  0 'a.txt:1:hello\na.txt:2:Hello\n' -H -n -S '(?i)HEL(?-i)lo' a.txt
check inline_i_after_upper 0 'a.txt:3:HELLO\n' -H -n -S 'HEL(?i)lo' a.txt
check inline_s_no_poison  0 "$H3" -H -n -S '(?s)hello' a.txt
check inline_x_no_poison  0 "$H3" -H -n -S '(?x)h e l l o' a.txt
check inline_x_comment_no_poison 0 "$H3" -H -n -S '(?x)hello # FOO' a.txt

# --- -F and multiple patterns: union decision ---------------------
check fixed_lower         0 "$H3" -H -n -S -F hello a.txt
check fixed_upper         0 "$H2" -H -n -S -F Hello a.txt
check fixed_metachar_lower 0 'f.txt:1:a.c\nf.txt:2:A.C\nf.txt:3:A.c\n' -H -n -S -F 'a.c' f.txt
check fixed_metachar_upper 0 'f.txt:3:A.c\n' -H -n -S -F 'A.c' f.txt
check regex_dot_lower     0 'f.txt:1:a.c\nf.txt:2:A.C\nf.txt:3:A.c\nf.txt:4:abc\n' -H -n -S 'a.c' f.txt
check multi_e_lower       0 "$H3$FOO3" -H -n -S -e hello -e foo a.txt
check multi_e_poison      0 'a.txt:1:hello\na.txt:5:FOO!\n' -H -n -S -e hello -e FOO a.txt
check multi_e_poison_rev  0 'a.txt:1:hello\na.txt:5:FOO!\n' -H -n -S -e FOO -e hello a.txt
check multi_e_fixed_poison 0 'a.txt:1:hello\na.txt:5:FOO!\n' -H -n -S -F -e hello -e FOO a.txt
check pattern_file_lower  0 "$H3$FOO3" -H -n -S -f p_lower.txt a.txt
check pattern_file_poison 0 'a.txt:1:hello\na.txt:5:FOO!\n' -H -n -S -f p_poison.txt a.txt
check pattern_file_upper  0 'a.txt:2:Hello\na.txt:7:bar\n' -H -n -S -f p_upper.txt a.txt

# --- Unicode decision and simple folding --------------------------
check unicode_lower_word  0 'c.txt:1:émile\nc.txt:2:Émile\nc.txt:3:ÉMILE\n' -H -n -S 'émile' c.txt
check unicode_upper_word  0 'c.txt:2:Émile\n' -H -n -S 'Émile' c.txt
check unicode_e_lower     0 'u.txt:1:é\nu.txt:2:É\n' -H -n -S 'é' u.txt
check unicode_e_upper     0 'u.txt:2:É\n' -H -n -S 'É' u.txt
check unicode_class_lower 0 'u.txt:1:é\nu.txt:2:É\n' -H -n -S '[é]' u.txt
check unicode_class_upper 0 'u.txt:2:É\n' -H -n -S '[É]' u.txt
check unicode_neg_lower   0 'u.txt:3:σ\nu.txt:4:Σ\nu.txt:5:ς\nu.txt:6:k\nu.txt:7:K\nu.txt:8:K\nu.txt:9:i\nu.txt:10:I\nu.txt:11:İ\nu.txt:12:ı\nu.txt:13:ß\nu.txt:14:ẞ\n' -H -n -S '[^é]' u.txt
check unicode_neg_upper   0 'u.txt:1:é\nu.txt:3:σ\nu.txt:4:Σ\nu.txt:5:ς\nu.txt:6:k\nu.txt:7:K\nu.txt:8:K\nu.txt:9:i\nu.txt:10:I\nu.txt:11:İ\nu.txt:12:ı\nu.txt:13:ß\nu.txt:14:ẞ\n' -H -n -S '[^É]' u.txt
check fold_sigma_lower    0 'u.txt:3:σ\nu.txt:4:Σ\nu.txt:5:ς\n' -H -n -S 'σ' u.txt
check fold_sigma_final    0 'u.txt:3:σ\nu.txt:4:Σ\nu.txt:5:ς\n' -H -n -S 'ς' u.txt
check fold_sigma_upper    0 'u.txt:4:Σ\n' -H -n -S 'Σ' u.txt
check fold_k_lower_kelvin 0 'u.txt:6:k\nu.txt:7:K\nu.txt:8:K\n' -H -n -S 'k' u.txt
check fold_k_upper        0 'u.txt:7:K\n' -H -n -S 'K' u.txt
check fold_i_no_turkish   0 'u.txt:9:i\nu.txt:10:I\n' -H -n -S 'i' u.txt
check fold_i_upper        0 'u.txt:10:I\n' -H -n -S 'I' u.txt
check fold_sharp_s_lower  0 'u.txt:13:ß\nu.txt:14:ẞ\n' -H -n -S 'ß' u.txt
check fold_sharp_s_upper  0 'u.txt:14:ẞ\n' -H -n -S 'ẞ' u.txt

# --- composition: modes keep original case ------------------------
check only_matching_lower 0 'a.txt:ll\na.txt:ll\na.txt:LL\n' -H -o -S 'l+' a.txt
check only_matching_upper 0 'a.txt:LL\n' -H -o -S 'L+' a.txt
check count_lower         0 'a.txt:3\n' -H -n -c -S hello a.txt
check count_matches_lower 0 'a.txt:6\n' -H -n --count-matches -S 'l' a.txt
check count_matches_upper 0 'a.txt:2\n' -H -n --count-matches -S 'L' a.txt
check invert_lower        0 "$FOO3$BAR3"'a.txt:10:zebra\n' -H -n -v -S hello a.txt
check files_with          0 'a.txt\n' -H -n -j1 -l -S hello a.txt b.txt
check files_without       0 'b.txt\n' -H -n -j1 --files-without-match -S hello a.txt b.txt
check max_count           0 'a.txt:1:hello\na.txt:2:Hello\n' -H -n -m2 -S hello a.txt
check quiet_match         0 '' -q -S hello a.txt
check quiet_no_match      1 '' -q -S Zebra a.txt
check column_lower        0 'a.txt:1:2:hello\na.txt:2:2:Hello\na.txt:3:2:HELLO\n' -H -n --column -S ello a.txt
check context_upper       0 'a.txt-1-hello\na.txt:2:Hello\na.txt-3-HELLO\n' -H -n -C1 -S Hello a.txt
check word_lower          0 "$FOO3" -H -n -w -S foo a.txt
check word_upper          0 'a.txt:6:Foo!\n' -H -n -w -S Foo a.txt
check line_lower          0 "$H3" -H -n -x -S hello a.txt
check line_upper          0 "$H2" -H -n -x -S Hello a.txt
check replace_upper_text_no_poison 0 'a.txt:1:FOO\na.txt:2:FOO\na.txt:3:FOO\n' -H -n -S -r FOO hello a.txt
check replace_keeps_case  0 'a.txt:1:[hel]lo\na.txt:2:[Hel]lo\na.txt:3:[HEL]LO\n' -H -n -S -r '[$0]' hel a.txt
check replace_capture_case 0 'a.txt:1:hllo\na.txt:2:Hllo\na.txt:3:HLLO\n' -H -n -S -r '$1' '(h)el' a.txt
check pcre2_smart_lower   0 "$H3" -H -n -P -S hello a.txt
check_stdin stdin_lower   0 'hello\nHello\nHELLO\n' 'hello\nHello\nHELLO\n' -S hello
check_stdin stdin_upper   0 'Hello\n' 'hello\nHello\nHELLO\n' -S Hello

# --- errors: no negation, no =value, bad pattern ------------------
check_err err_no_smart_case    -H -n --no-smart-case hello a.txt
check_err err_no_ignore_case   -H -n --no-ignore-case hello a.txt
check_err err_no_case_sensitive -H -n --no-case-sensitive hello a.txt
check_err err_smart_eq_value   -H -n --smart-case=true hello a.txt
check_err err_ignore_eq_value  -H -n --ignore-case=1 hello a.txt
check_err err_sensitive_eq_value -H -n --case-sensitive=x hello a.txt
check_err err_smart_bad_regex  -H -n -S '[' a.txt

total=$((pass + fail))
echo "VERIFY SMARTCASE $pass/$total"
[ "$fail" -eq 0 ]
