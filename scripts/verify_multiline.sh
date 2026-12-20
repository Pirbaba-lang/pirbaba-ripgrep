#!/bin/sh
# verify_multiline.sh -- Step 6 multiline/dotall/CRLF verification.
#
# Pins -U/--multiline (match spans lines, every spanned line
# printed once as a match line, -o prefixes each physical line,
# -c/--count-matches count spanning matches, context wraps the
# whole span, -v/-r/-l/-m interplay, literal \n or an actual
# newline in the pattern is exit 2 without -U, incl. -F),
# --multiline-dotall (inert without -U; '.' crosses \n only with
# both, or via (?s)/(?s:...) under -U; (?-s:...) opts back out;
# greedy vs lazy span), anchors under -U (^/$ per line, \A/\z
# buffer ends, ^$ empty lines, final line without LF), and
# --crlf ($/^ treat \r\n as terminator, printed \r preserved,
# -o/-x, \r$ legal only without --crlf, (?R)(?m), lone-CR lines,
# dotall needs two dots for \r\n). --no-multiline /
# --no-multiline-dotall / --no-crlf are last-wins.
# Expected stdout is hardcoded, byte-exact incl. \r (cross-checked
# against rg 14.1.0); no rg is needed at run time. Note the known
# standing divergence this exposes: prg strips a trailing \r
# unconditionally, so plain (no --crlf) CRLF cases pin rg's
# \r-is-part-of-the-line bytes and will FAIL until that is fixed.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_multiline.sh
#   sh scripts/verify_multiline.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# RIPGREP_CONFIG_PATH is unset. Exit 0 = all passed, 1 = any
# failed or binary missing, 2 = usage error. Last line is always:
#   VERIFY MULTILINE <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_multiline.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_multiline: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_multiline.sh [PRG]" >&2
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
            echo "FAIL verify_multiline: PRG binary not executable: $PRG" >&2
            echo "VERIFY MULTILINE 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_multiline: PRG binary not found: $PRG" >&2
            echo "VERIFY MULTILINE 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-multiline.XXXXXX") || {
    echo "FAIL verify_multiline: cannot create temp dir" >&2
    echo "VERIFY MULTILINE 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_multiline: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY MULTILINE 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

printf 'alpha\nbeta\ngamma\nbeta\nomega' >"$tmp/m.txt"
printf 'needle one\r\nplain\r\nneedle two\r\nlast' >"$tmp/c.txt"
printf 'a\nb\na\nb\n' >"$tmp/d.txt"
printf '\n\nmid\n\n' >"$tmp/e.txt"
printf 'x\ry\nx\ny\n' >"$tmp/s.txt"
for f in m.txt c.txt d.txt e.txt s.txt; do
    if [ ! -s "$tmp/$f" ]; then
        echo "FAIL verify_multiline: corpus fixture missing/empty: $f" >&2
        echo "VERIFY MULTILINE 0/1"
        exit 1
    fi
done
cd "$tmp" || {
    echo "FAIL verify_multiline: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY MULTILINE 0/1"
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
        echo "PASS verify_multiline/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_multiline/$_name: exit $_code (want $_want)"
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
        echo "PASS verify_multiline/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_multiline/$_name: exit $_code (want 2)"
        echo "--- actual stdout ---"; cat "$tmp/out"
        echo "--- actual stderr ---"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}

AB='m.txt:1:alpha\nm.txt:2:beta\n'
NL_PAT=$(printf 'alpha\nbeta')

# --- -U basics: spanning, printing, modes --------------------------
check span_two_lines     0 "$AB" -H -n -U 'alpha\nbeta' m.txt
check span_long_flag     0 "$AB" -H -n --multiline 'alpha\nbeta' m.txt
check span_three_lines   0 'm.txt:2:beta\nm.txt:3:gamma\nm.txt:4:beta\n' -H -n -U 'beta\ngamma\nbeta' m.txt
check span_to_eof_no_lf  0 'm.txt:4:beta\nm.txt:5:omega\n' -H -n -U 'beta\nomega' m.txt
check span_actual_newline 0 "$AB" -H -n -U "$NL_PAT" m.txt
check span_fixed_newline 0 "$AB" -H -n -U -F "$NL_PAT" m.txt
check fixed_backslash_n_no_match 1 '' -H -n -U -F 'alpha\nbeta' m.txt
check span_only_matching 0 "$AB" -H -n -U -o 'alpha\nbeta' m.txt
check span_count         0 'm.txt:1\n' -H -n -U -c 'alpha\nbeta' m.txt
check span_count_matches 0 'd.txt:2\n' -H -n -U --count-matches 'a\nb' d.txt
check span_count_repeat  0 'd.txt:2\n' -H -n -U -c 'a\nb' d.txt
check span_files_with    0 'm.txt\n' -H -n -U -l 'alpha\nbeta' m.txt
check span_context_after 0 'm.txt:1:alpha\nm.txt:2:beta\nm.txt-3-gamma\n' -H -n -U -C1 'alpha\nbeta' m.txt
check span_context_before 0 'm.txt-1-alpha\nm.txt:2:beta\nm.txt:3:gamma\n' -H -n -U -B1 'beta\ngamma' m.txt
check span_invert        0 'm.txt:3:gamma\nm.txt:4:beta\nm.txt:5:omega\n' -H -n -U -v 'alpha\nbeta' m.txt
check span_replace       0 'm.txt:1:X\n' -H -n -U -r X 'alpha\nbeta' m.txt
check span_max_count     0 'm.txt:2:beta\n' -H -n -U -m1 beta m.txt
check span_no_match      1 '' -H -n -U 'alpha\ngamma' m.txt
check_err err_newline_without_u    -H -n 'alpha\nbeta' m.txt
check_err err_actual_nl_without_u  -H -n "$NL_PAT" m.txt
check_err err_fixed_nl_without_u   -H -n -F "$NL_PAT" m.txt
check no_multiline_then_u 0 "$AB" -H -n --no-multiline -U 'alpha\nbeta' m.txt
check_err err_u_then_no_multiline  -H -n -U --no-multiline 'alpha\nbeta' m.txt

# --- dotall: flag pair, inline (?s), scoping, greediness -----------
check dot_no_dotall      1 '' -H -n -U 'alpha.beta' m.txt
check dotall_without_u   1 '' -H -n --multiline-dotall 'alpha.beta' m.txt
check dotall_with_u      0 "$AB" -H -n -U --multiline-dotall 'alpha.beta' m.txt
check dotall_long_pair   0 "$AB" -H -n --multiline --multiline-dotall 'alpha.beta' m.txt
check dotall_inline_s    0 "$AB" -H -n -U '(?s)alpha.beta' m.txt
check dotall_inline_no_u 1 '' -H -n '(?s)alpha.beta' m.txt
check dotall_scoped      0 'm.txt:1:alpha\nm.txt:2:beta\nm.txt:3:gamma\nm.txt:4:beta\n' -H -n -U -o '(?s:alpha.+)beta' m.txt
check dotall_opt_out     1 '' -H -n -U --multiline-dotall '(?-s:alpha.)beta' m.txt
check dotall_negated_flag 1 '' -H -n -U --multiline-dotall --no-multiline-dotall 'alpha.beta' m.txt
check dotall_greedy      0 'm.txt:1:alpha\nm.txt:2:beta\nm.txt:3:gamma\nm.txt:4:beta\n' -H -n -U --multiline-dotall -o 'alpha.+beta' m.txt
check dotall_lazy        0 "$AB" -H -n -U --multiline-dotall -o 'alpha.+?beta' m.txt
check dotall_star_no_span 1 '' -H -n -U 'beta.*omega' m.txt
check dotall_star_span   0 'm.txt:2:beta\nm.txt:3:gamma\nm.txt:4:beta\nm.txt:5:omega\n' -H -n -U --multiline-dotall 'beta.*omega' m.txt

# --- anchors under -U ----------------------------------------------
check anchor_caret_dollar 0 'm.txt:2:beta\nm.txt:4:beta\n' -H -n -U '^beta$' m.txt
check anchor_inline_m    0 'm.txt:2:beta\nm.txt:4:beta\n' -H -n -U '(?m)^beta$' m.txt
check anchor_big_a       0 'm.txt:1:alpha\n' -H -n -U '\Aalpha' m.txt
check anchor_big_z       0 'm.txt:5:omega\n' -H -n -U 'omega\z' m.txt
check anchor_dollar_no_lf 0 'm.txt:5:omega\n' -H -n -U 'omega$' m.txt
check anchor_empty_lines 0 'e.txt:1:\ne.txt:2:\ne.txt:4:\n' -H -n -U '^$' e.txt

# --- CRLF: --crlf, \r preservation, lone CR, dotall over \r\n ------
check crlf_plain_dollar_no_match 1 '' -H -n 'one$' c.txt
check crlf_dollar        0 'c.txt:1:needle one\r\n' -H -n --crlf 'one$' c.txt
check crlf_whole_line    0 'c.txt:2:plain\r\n' -H -n --crlf '^plain$' c.txt
check crlf_only_matching 0 'c.txt:1:one\r\n' -H -n -o --crlf 'one$' c.txt
check crlf_line_regexp   0 'c.txt:1:needle one\r\n' -H -n -x --crlf 'needle one' c.txt
check crlf_line_regexp_plain_no 1 '' -H -n -x 'needle one' c.txt
check crlf_no_then_yes   0 'c.txt:1:needle one\r\n' -H -n --no-crlf --crlf 'one$' c.txt
check crlf_yes_then_no   1 '' -H -n --crlf --no-crlf 'one$' c.txt
check crlf_backslash_r_plain 0 'c.txt:1:needle one\r\n' -H -n 'one\r$' c.txt
check_err err_backslash_r_crlf -H -n --crlf 'one\r$' c.txt
check crlf_span_raw      0 'c.txt:1:needle one\r\nc.txt:2:plain\r\n' -H -n -U 'one\r\nplain' c.txt
check crlf_span_lf_only_no 1 '' -H -n -U 'one\nplain' c.txt
check crlf_span_lf_crlf_no 1 '' -H -n -U --crlf 'one\nplain' c.txt
check crlf_u_anchor      0 'c.txt:2:plain\r\n' -H -n -U --crlf '^plain$' c.txt
check crlf_u_anchor_plain_no 1 '' -H -n -U '^plain$' c.txt
check crlf_inline_r_m    0 'c.txt:2:plain\r\n' -H -n '(?R)(?m)^plain$' c.txt
check crlf_u_backslash_r_dollar 0 'c.txt:1:needle one\r\n' -H -n -U 'one\r$' c.txt
check crlf_u_crlf_backslash_r_no 1 '' -H -n -U --crlf 'one\r$' c.txt
# --crlf also makes the printer terminate the final LF-less line
# with \r\n (rg 14.1.0); plain mode prints it with \n only.
check crlf_final_line_terminator 0 'c.txt:4:last\r\n' -H -n --crlf 'last$' c.txt
check plain_final_line_terminator 0 'c.txt:4:last\n' -H -n 'last$' c.txt
check lone_cr_matchable  0 's.txt:1:x\ry\n' -H -n 'x\ry' s.txt
check lone_cr_crlf_dollar 0 's.txt:1:x\ry\ns.txt:2:x\n' -H -n --crlf 'x$' s.txt
check lone_cr_plain_dollar 0 's.txt:2:x\n' -H -n 'x$' s.txt
check crlf_dotall_two_dots 0 'c.txt:1:needle one\r\nc.txt:2:plain\r\n' -H -n -U --multiline-dotall 'one..plain' c.txt
check crlf_dotall_one_dot_no 1 '' -H -n -U --multiline-dotall 'one.plain' c.txt
check crlf_dotall_crlf_one_dot_no 1 '' -H -n -U --crlf --multiline-dotall 'one.plain' c.txt

total=$((pass + fail))
echo "VERIFY MULTILINE $pass/$total"
[ "$fail" -eq 0 ]
