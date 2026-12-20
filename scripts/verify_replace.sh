#!/bin/sh
# verify_replace.sh -- Step 6 replace/capture verification.
#
# Pins -r/--replace capture expansion: $0, numbered groups
# (swap, repeat, nested, group 10 vs ${1}0, last iteration of a
# quantified group, non-participating alternation branch), named
# groups ((?P<name>...) and (?<name>...), $name and ${name}),
# template edges (longest-name rule, $$, unknown group/name,
# trailing $, ${}, unterminated ${1), empty replacement and
# empty-match patterns, -o/-n/context interplay, -F and -i
# (capture text keeps the matched case), and counts: -c counts
# matching lines, --count-matches counts occurrences, for a
# capture pattern. Replacement rewrites printed output only;
# the searched file must stay byte-identical. Expected stdout
# is hardcoded per case (cross-checked against upstream rg);
# no rg is needed at run time.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_replace.sh
#   sh scripts/verify_replace.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# Output contract: file matches print "path:text"
# ("path:lineno:text" with -n, "path-lineno-text" for context,
# "path:count" with -c/--count-matches); exit 0 match /
# 1 no match / 2 usage error; stderr must stay empty except
# on the exit-2 case. RIPGREP_CONFIG_PATH is unset so a
# caller's config cannot change what is measured.
#
# Exit status: 0 = all cases passed, 1 = any case failed or
# binary missing/not executable, 2 = usage error. Last line is
# always:  VERIFY REPLACE <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_replace.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_replace: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_replace.sh [PRG]" >&2
    exit 2
fi
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;                       # absolute: keep as is
    */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
    *) ;;                        # bare name: PATH lookup
esac
case "$PRG" in
    */*)
        if [ ! -f "$PRG" ] || [ ! -x "$PRG" ]; then
            echo "FAIL verify_replace: PRG binary not executable: $PRG" >&2
            echo "VERIFY REPLACE 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_replace: PRG binary not found: $PRG" >&2
            echo "VERIFY REPLACE 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-replace.XXXXXX") || {
    echo "FAIL verify_replace: cannot create temp dir" >&2
    echo "VERIFY REPLACE 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_replace: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY REPLACE 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cat >"$tmp/r.txt" <<'EOF'
hello world hello
foo bar
id=123 id=45
user@example.com needle
abcdefghij
ababab
cat cat cat
2026-12-20
ab
EOF
if [ ! -s "$tmp/r.txt" ]; then
    echo "FAIL verify_replace: corpus fixture missing/empty" >&2
    echo "VERIFY REPLACE 0/1"
    exit 1
fi
cd "$tmp" || {
    echo "FAIL verify_replace: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY REPLACE 0/1"
    exit 1
}

pass=0
fail=0

# check <name> <want-exit> <expected-stdout> <args...>
# Expected stdout uses \n escapes; compared byte-exact, and
# stderr must be empty (a warning is a divergence).
check() {
    _name=$1
    _want=$2
    _exp=$3
    shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_replace/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_replace/$_name: exit $_code, expected $_want"
        echo "--- expected stdout ---"
        cat "$tmp/exp"
        echo "--- actual stdout ---"
        cat "$tmp/out"
        echo "--- actual stderr ---"
        cat "$tmp/err"
        echo "--- end ---"
        fail=$((fail + 1))
    fi
}

# --- Basic forms: every match on the line is replaced ----------------
check basic_literal 0 'r.txt:bye world bye\n' -r 'bye' hello r.txt
check basic_long 0 'r.txt:bye world bye\n' --replace 'bye' hello r.txt
check basic_equals 0 'r.txt:bye world bye\n' --replace=bye hello r.txt
check basic_empty_replacement 0 'r.txt: world \n' -r '' hello r.txt
check basic_no_match 1 '' -r 'bye' zzz_no_such_word r.txt

# --- Numbered captures -------------------------------------------------
check capture_whole0 0 'r.txt:[hello] world [hello]\n' -r '[$0]' hello r.txt
check capture_group1 0 'r.txt:[hello] world [hello]\n' -r '[$1]' '(hello)' r.txt
check capture_swap 0 'r.txt:bar foo\n' -r '$2 $1' '(foo) (bar)' r.txt
check capture_repeat 0 'r.txt:hello-hello-hello world hello-hello-hello\n' \
    -r '$1-$1-$1' '(hello)' r.txt
check capture_braced 0 'r.txt:helloa world helloa\n' -r '${1}a' '(hello)' r.txt
# Nested groups: $1 is the outer span, $2/$3 the inner spans.
check capture_nested 0 'r.txt:abcdef|abc|defghij\n' \
    -r '$1|$2|$3' '((abc)(def))' r.txt
# $10 is group 10 (longest name); ${1}0 is group 1 + literal 0.
check capture_group10 0 'r.txt:[j]\n' \
    -r '[$10]' '(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)' r.txt
check capture_group1_zero 0 'r.txt:[a0]\n' \
    -r '[${1}0]' '(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)' r.txt
# A quantified group expands to its last iteration.
# (ab)+ also hits the 'ab' opening line 5 and line 9.
check capture_last_iter 0 'r.txt:[ab]cdefghij\nr.txt:[ab]\nr.txt:[ab]\n' \
    -r '[$1]' '(ab)+' r.txt
# The untaken alternation branch expands empty, per match.
check capture_nonparticipating 0 'r.txt:<foo|> <|bar>\n' \
    -r '<$1|$2>' '(foo)|(bar)' r.txt
# Date-shaped multi-group reorder.
check capture_date_reorder 0 'r.txt:20/12/2026\n' \
    -r '$3/$2/$1' '([0-9]+)-([0-9]+)-([0-9]+)' r.txt

# --- Named captures ------------------------------------------------------
check capture_named_p 0 'r.txt:user@x.com needle\n' \
    -r '$who@x' '(?P<who>\w+)@example' r.txt
check capture_named_angle 0 'r.txt:user@x.com needle\n' \
    -r '$who@x' '(?<who>\w+)@example' r.txt
# ${name} disambiguates from following literal text.
check capture_named_braced 0 'r.txt:userxexample.com needle\n' \
    -r '${who}x' '(?P<who>\w+)@' r.txt
# Numbered reference still works alongside a named group.
check capture_named_numbered 0 'r.txt:[user].com needle\n' \
    -r '[$1]' '(?P<who>\w+)@example' r.txt

# --- Template edges -------------------------------------------------------
# Longest-name rule: $1a is the unknown group "1a", not $1 + a.
check template_longest_name 0 'r.txt:[] world []\n' -r '[$1a]' '(hello)' r.txt
check template_dollar_dollar 0 'r.txt:$5 world $5\n' -r '$$5' hello r.txt
check template_dollar_group 0 'r.txt:$hello world $hello\n' \
    -r '$$$1' '(hello)' r.txt
# Unknown group/name expands empty, never an error.
check template_unknown_group 0 'r.txt:<> world <>\n' -r '<$9>' '(hello)' r.txt
check template_unknown_name 0 'r.txt:<> world <>\n' \
    -r '<$nosuchname>' '(hello)' r.txt
# A trailing $ starts no reference and prints literally.
check template_trailing_dollar 0 'r.txt:end$ world end$\n' -r 'end$' hello r.txt
# ${} is no valid reference: rg prints it literally.
check template_empty_ref 0 'r.txt:[${}] world [${}]\n' -r '[${}]' hello r.txt
check template_unterminated 0 'r.txt:[${1] world [${1]\n' \
    -r '[${1]' '(hello)' r.txt

# --- Modes: -o, -n, context, -F, -i, empty match -------------------------
# -o prints only the expanded replacement, one line per match.
check mode_only_matching 0 'r.txt:123\nr.txt:45\n' \
    -o -r '$1' 'id=([0-9]+)' r.txt
check mode_only_line_numbers 0 'r.txt:3:123\nr.txt:3:45\n' \
    -o -n -r '$1' 'id=([0-9]+)' r.txt
# Context lines print unreplaced; only matched lines change.
check mode_context_unreplaced 0 \
    'r.txt:1:bye world bye\nr.txt-2-foo bar\n' \
    -n -A 1 -r 'bye' hello r.txt
check mode_fixed_strings 0 'r.txt:dog dog dog\n' -F -r 'dog' cat r.txt
# -i matches any case; $0 keeps the matched text's own case.
check mode_ignore_case_capture 0 'r.txt:[hello] world [hello]\n' \
    -i -r '[$0]' HELLO r.txt
# Empty matches are replaced at every position, incl. line end.
printf 'ab\n' >e.txt
check mode_empty_match 0 'e.txt:[]a[]b[]\n' -r '[]' 'x*' e.txt

# --- Counts: lines vs occurrences -----------------------------------------
# (hello) hits line 1 twice: -c counts 1 line, --count-matches 2.
check count_lines_capture 0 'r.txt:1\n' -c '(hello)' r.txt
check count_matches_capture 0 'r.txt:2\n' --count-matches '(hello)' r.txt
check count_matches_multi_line 0 'r.txt:3\n' --count-matches '(cat)' r.txt
check count_no_match 1 '' -c '(zzz_no_such_word)' r.txt

# --- Errors and file safety ------------------------------------------------
# -r without its argument: exit 2, nothing on stdout (stderr free).
"$PRG" -r >"$tmp/out" 2>"$tmp/err" </dev/null
code=$?
if [ "$code" -eq 2 ] && [ ! -s "$tmp/out" ]; then
    echo "PASS verify_replace/error_missing_arg"
    pass=$((pass + 1))
else
    echo "FAIL verify_replace/error_missing_arg: exit $code, expected 2"
    cat "$tmp/out" "$tmp/err"
    fail=$((fail + 1))
fi

# Replacement rewrites printed output only; the file is untouched.
cp r.txt "$tmp/r.before"
"$PRG" -r 'bye' hello r.txt >"$tmp/out" 2>"$tmp/err" </dev/null
code=$?
if [ "$code" -eq 0 ] && cmp -s "$tmp/r.before" r.txt; then
    echo "PASS verify_replace/file_unchanged"
    pass=$((pass + 1))
else
    echo "FAIL verify_replace/file_unchanged: exit $code, expected 0"
    cat "$tmp/err"
    fail=$((fail + 1))
fi

total=$((pass + fail))
echo "VERIFY REPLACE $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
