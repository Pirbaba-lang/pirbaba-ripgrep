#!/bin/sh
# verify_exitcodes.sh -- Step 6 exit-code verification: the
# 0/1/2 contract and its precedence, only. Distinct from the
# feature verify_*.sh scripts (which pin what a mode prints)
# and from wired_cases.sh (which pins error message shape):
# here every case exists to pin which code wins when match,
# no-match and error combine, across plain/-c/-l/-q/-v/-m,
# --files, --files-without-match, stdin, directories and
# usage errors. Stdout is still compared byte-exact and
# stderr must be empty/nonempty as named, so a right code
# reached by not searching (or by swallowing an error) FAILs.
#
# Contract (docs/CLI.md, src/st4_exitcode2.prr model):
#   0 = at least one match (also --help/--version/--files
#       listing something), 1 = no match and no error,
#   2 = error (usage, bad regex, unreadable/missing path).
#   2 beats 0 beats 1: partial results still print, the
#   error still reports on stderr, the code is 2. -q is no
#   exception for an explicitly named missing path, in
#   either order: main.prr collects and stats every path
#   before searching, so the error is recorded before -q
#   can stop at the match. (Upstream rg 14.1.0 exits 0 for
#   -q match-plus-missing in either order; the collect-
#   first behaviour above is this repo's pinned contract,
#   and src/st4_exitcode2.prr's order model does not
#   describe it.)
# Broken pipe is deliberately not pinned: it is racy to
# stage in sh and rg/model disagree on its code.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_exitcodes.sh
#   sh scripts/verify_exitcodes.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# Output contract: matches print "path:text", -c prints
# "path:count" (zero counts suppressed), stdin prints bare
# text ("-:text" for an explicit '-'); RIPGREP_CONFIG_PATH
# is unset so a caller's config cannot change the codes.
#
# Exit status: 0 = all cases passed, 1 = any case failed or
# binary missing/not executable, 2 = usage error. Last line
# is always:
#   VERIFY EXITCODES <passed>/<total> exit0=<n> exit1=<n> exit2=<n>
# where exitN counts the cases pinning that code.

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_exitcodes.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_exitcodes: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_exitcodes.sh [PRG]" >&2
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
            echo "FAIL verify_exitcodes: PRG binary not executable: $PRG" >&2
            echo "VERIFY EXITCODES 0/1 exit0=0 exit1=0 exit2=0"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_exitcodes: PRG binary not found: $PRG" >&2
            echo "VERIFY EXITCODES 0/1 exit0=0 exit1=0 exit2=0"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-exitcodes.XXXXXX") || {
    echo "FAIL verify_exitcodes: cannot create temp dir" >&2
    echo "VERIFY EXITCODES 0/1 exit0=0 exit1=0 exit2=0"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_exitcodes: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY EXITCODES 0/1 exit0=0 exit1=0 exit2=0"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Corpus: a.txt matches twice, b.txt never, sub/c.txt once;
# empty.txt and emptydir/ match nothing because they hold
# nothing; nope.txt never exists.
mkdir -p "$tmp/sub" "$tmp/emptydir"
printf 'alpha needle\nbeta\ngamma needle\n' >"$tmp/a.txt"
printf 'delta\n' >"$tmp/b.txt"
printf 'needle sub\n' >"$tmp/sub/c.txt"
: >"$tmp/empty.txt"
if [ ! -s "$tmp/a.txt" ] || [ ! -s "$tmp/sub/c.txt" ]; then
    echo "FAIL verify_exitcodes: corpus fixture missing/empty" >&2
    echo "VERIFY EXITCODES 0/1 exit0=0 exit1=0 exit2=0"
    exit 1
fi
cd "$tmp" || {
    echo "FAIL verify_exitcodes: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY EXITCODES 0/1 exit0=0 exit1=0 exit2=0"
    exit 1
}

pass=0
fail=0
n0=0
n1=0
n2=0

# judge <name> <want-exit> <expected-stdout> <err:empty|nonempty>
# Expected stdout uses \n escapes, compared byte-exact; the
# special expected value '*' means any non-empty stdout
# (--help/--version wording is not this script's contract).
# Reads $tmp/out, $tmp/err and $_code from the caller.
judge() {
    case "$2" in
        0) n0=$((n0 + 1)) ;;
        1) n1=$((n1 + 1)) ;;
        2) n2=$((n2 + 1)) ;;
    esac
    _why=""
    [ "$_code" -eq "$2" ] || _why="$_why exit=$_code,want=$2"
    if [ "$3" = '*' ]; then
        [ -s "$tmp/out" ] || _why="$_why stdout-empty"
    else
        printf '%b' "$3" >"$tmp/exp"
        cmp -s "$tmp/exp" "$tmp/out" || _why="$_why stdout-differs"
    fi
    if [ "$4" = empty ] && [ -s "$tmp/err" ]; then
        _why="$_why stderr-nonempty"
    fi
    if [ "$4" = nonempty ] && [ ! -s "$tmp/err" ]; then
        _why="$_why stderr-empty"
    fi
    if [ -z "$_why" ]; then
        echo "PASS verify_exitcodes/$1"
        pass=$((pass + 1))
    else
        echo "FAIL verify_exitcodes/$1:$_why"
        echo "--- actual stdout ---"
        cat "$tmp/out"
        echo "--- actual stderr ---"
        cat "$tmp/err"
        echo "--- end ---"
        fail=$((fail + 1))
    fi
}

# check <name> <want-exit> <expected-stdout> <err> <args...>
# stdin is /dev/null so a missing pattern can never block.
check() {
    _name=$1; _want=$2; _exp=$3; _err=$4
    shift 4
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    judge "$_name" "$_want" "$_exp" "$_err"
}

# check_stdin <name> <want-exit> <expected-stdout> <err> <input> <args...>
check_stdin() {
    _name=$1; _want=$2; _exp=$3; _err=$4; _input=$5
    shift 5
    printf '%b' "$_input" | "$PRG" "$@" >"$tmp/out" 2>"$tmp/err"
    _code=$?
    judge "$_name" "$_want" "$_exp" "$_err"
}

# --- Exit 0: a match (or info/listing) and no error -----------
check match_file 0 'a.txt:alpha needle\na.txt:gamma needle\n' empty \
    needle a.txt
check match_multi_file 0 'a.txt:alpha needle\na.txt:gamma needle\n' empty \
    needle a.txt b.txt
check match_dir 0 'sub/c.txt:needle sub\n' empty needle sub
check_stdin match_stdin 0 'x needle\n' empty 'x needle\ny\n' needle
check_stdin match_stdin_dash 0 '-:x needle\n' empty 'x needle\ny\n' \
    needle -
check count_match 0 'a.txt:2\n' empty -c needle a.txt
check list_match 0 'a.txt\n' empty -l needle a.txt b.txt
check files_without_some 0 'b.txt\n' empty \
    --files-without-match needle a.txt b.txt
check quiet_match 0 '' empty -q needle a.txt
check invert_some 0 'a.txt:beta\n' empty -v needle a.txt
check empty_pattern_matches_all 0 \
    'a.txt:alpha needle\na.txt:beta\na.txt:gamma needle\n' empty '' a.txt
check maxcount_match 0 'a.txt:alpha needle\n' empty -m 1 needle a.txt
check files_listing 0 'sub/c.txt\n' empty --files sub
check help_exit0 0 '*' empty --help
check version_exit0 0 '*' empty --version

# --- Exit 1: no match and no error ----------------------------
check nomatch_file 1 '' empty zzz a.txt
check nomatch_multi_file 1 '' empty zzz a.txt b.txt
check nomatch_dir 1 '' empty zzz sub
check_stdin nomatch_stdin 1 '' empty 'x\ny\n' zzz
check count_zero_suppressed 1 '' empty -c zzz a.txt
check list_none 1 '' empty -l zzz a.txt b.txt
check files_without_none 1 '' empty \
    --files-without-match needle a.txt sub/c.txt
check quiet_nomatch 1 '' empty -q zzz a.txt
check invert_none 1 '' empty -v '.' a.txt
check empty_file 1 '' empty needle empty.txt
check empty_dir 1 '' empty needle emptydir
check maxcount_zero 1 '' empty -m 0 needle a.txt
check files_empty_dir 1 '' empty --files emptydir
check dashdash_pattern_nomatch 1 '' empty -- -needle a.txt

# --- Exit 2: error alone, and error beating match/no-match ----
check no_args 2 '' nonempty
check only_dashdash 2 '' nonempty --
check unknown_flag 2 '' nonempty --bogus-flag-xyz needle a.txt
check missing_flag_value 2 '' nonempty --max-count
check bad_flag_value 2 '' nonempty -m x needle a.txt
check bad_regex 2 '' nonempty '(' a.txt
check missing_path 2 '' nonempty needle nope.txt
# Partial results: matches print, error reports, code is 2 --
# in either path order, and in every output mode.
check match_and_missing 2 'a.txt:alpha needle\na.txt:gamma needle\n' \
    nonempty needle a.txt nope.txt
check missing_and_match 2 'a.txt:alpha needle\na.txt:gamma needle\n' \
    nonempty needle nope.txt a.txt
check nomatch_and_missing 2 '' nonempty zzz a.txt nope.txt
check count_match_and_missing 2 'a.txt:2\n' nonempty \
    -c needle a.txt nope.txt
check count_zero_and_missing 2 '' nonempty -c zzz a.txt nope.txt
check list_match_and_missing 2 'a.txt\n' nonempty \
    -l needle a.txt nope.txt
check files_without_and_missing 2 'b.txt\n' nonempty \
    --files-without-match needle b.txt nope.txt
check_stdin stdin_match_and_missing 2 '-:needle\n' nonempty \
    'needle\n' needle - nope.txt
check files_missing 2 '' nonempty --files nope
check files_listing_and_missing 2 'sub/c.txt\n' nonempty \
    --files sub nope
# -q never swallows a missing-path error: paths are
# collected before searching, so match-first, missing-first
# and no-match all stay 2 (see header).
check quiet_missing_only 2 '' nonempty -q needle nope.txt
check quiet_match_and_missing 2 '' nonempty -q needle a.txt nope.txt
check quiet_missing_before_match 2 '' nonempty \
    -q needle nope.txt a.txt
check quiet_nomatch_and_missing 2 '' nonempty -q zzz a.txt nope.txt

total=$((pass + fail))
echo "VERIFY EXITCODES $pass/$total exit0=$n0 exit1=$n1 exit2=$n2"
[ "$fail" -eq 0 ] || exit 1
exit 0
