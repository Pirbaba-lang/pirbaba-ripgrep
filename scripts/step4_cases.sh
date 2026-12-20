#!/bin/sh
# step4_cases.sh -- standalone Step 4 flag test cases for pirbaba-ripgrep.
#
# Covers exactly the Step 4 flag surface the coordinator is adding:
#   --generate complete-bash|complete-zsh|complete-fish|man
#   --engine <default|pcre2|auto>
#   --hyperlink-format <FORMAT>
#   --trim
# Nothing else is assumed: no --no-trim, no -P/--pcre2, no
# complete-powershell, no --pcre2-version.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/step4_cases.sh
#   sh scripts/step4_cases.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (relative to the caller's working
# directory; resolved before this script cd's into its temp corpus).
# A bare name is left for PATH lookup. An optional positional
# argument overrides PRG.
#
# These cases are written for the finished Step 4 flags, not for a
# binary that lacks them: there is no skip-if-absent path. If a flag
# is missing, its cases FAIL and the script exits 1 -- that failure
# is the signal that Step 4 is not done. Exit status: 0 if every
# case passed, 1 if any case failed or the binary is
# missing/not executable, 2 on usage error.
#
# The last line of output is always:
#   STEP4 CASES <passed>/<total>
#
# Output contract assumed (Steps 1-3): file matches print
# "path:text" ("path:lineno:text" with -n), context lines print
# "path-lineno-text" with -n, stdin prints bare text. Exit codes:
# 0 match / generated output, 1 no match, 2 error.
#
# Two engine cases are deliberately two-valued, because the repo
# has not yet ruled on them (docs/step3/pcre2-remaining.md 1.2):
# --engine=auto on a subset pattern and --engine=pcre2 on a
# lookahead pattern may either search correctly (exit 0, exact
# output) or refuse honestly (exit 2, empty stdout, message on
# stderr). What they may never do is answer with the wrong engine's
# result, exit 1, or fail silently. Everything else is pinned.

set -u

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/step4_cases.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "step4_cases: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/step4_cases.sh [PRG]" >&2
    exit 2
fi
if [ "$#" -eq 1 ]; then
    PRG=$1
fi

# Resolve PRG before cd-ing into the temp corpus, while a relative
# path still means what the caller meant.
if [ -z "${PRG:-}" ]; then
    PRG=./pirbaba-ripgrep
fi
case "$PRG" in
    /*) ;;                       # absolute: keep as is
    */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
    *) ;;                        # bare name: PATH lookup
esac

case "$PRG" in
    */*)
        if [ ! -x "$PRG" ]; then
            echo "FAIL step4_cases: PRG binary not executable: $PRG" >&2
            echo "STEP4 CASES 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL step4_cases: PRG binary not found: $PRG" >&2
            echo "STEP4 CASES 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step4.XXXXXX") || {
    echo "FAIL step4_cases: cannot create temp dir" >&2
    echo "STEP4 CASES 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT INT TERM

pass=0
fail=0

# --- corpus -----------------------------------------------------------
printf 'alpha needle beta\nneedle hay\nplain\n' >"$tmp/a.txt"
printf '    needle one\n\t needle two\nplain needle\n' >"$tmp/indent.txt"
printf '    needle head\n      context tail\n' >"$tmp/ctx.txt"
printf '  needle  spaced  \n' >"$tmp/spaced.txt"
printf 'nothing here\nquiet\n' >"$tmp/d.txt"

cd "$tmp" || {
    echo "FAIL step4_cases: cannot cd to temp corpus: $tmp" >&2
    echo "STEP4 CASES 0/1"
    exit 1
}

# --- helpers ----------------------------------------------------------
# Every helper runs "$PRG" with stdin from /dev/null (so a missing
# pattern can never block on a terminal), captures stdout/stderr to
# files, and records exactly one PASS or FAIL.

report_fail() {
    # report_fail <name> <want-exit> <got-exit>
    echo "FAIL step4_cases/$1: exit $3, expected $2"
    echo "--- expected stdout ---"
    cat "$tmp/exp"
    echo "--- actual stdout ---"
    cat "$tmp/out"
    echo "--- actual stderr ---"
    cat "$tmp/err"
    echo "--- end ---"
    fail=$((fail + 1))
}

# check_exact <name> <want-exit> <args...>
# Expected stdout must already be in "$tmp/exp"; compared byte-exact.
check_exact() {
    _name=$1
    _want=$2
    shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -ne "$_want" ] || ! cmp -s "$tmp/exp" "$tmp/out"; then
        report_fail "$_name" "$_want" "$_code"
    else
        echo "PASS step4_cases/$_name"
        pass=$((pass + 1))
    fi
}

# check_contains <name> <want-exit> <needle> <args...>
# Stdout must contain <needle> as a literal substring. Used where
# the output contract is not byte-pinned (generated completions and
# man page, hyperlink-wrapped paths).
check_contains() {
    _name=$1
    _want=$2
    _needle=$3
    shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    printf 'stdout containing: %s\n' "$_needle" >"$tmp/exp"
    case "$(cat "$tmp/out")" in
        *"$_needle"*)
            if [ "$_code" -eq "$_want" ]; then
                echo "PASS step4_cases/$_name"
                pass=$((pass + 1))
            else
                report_fail "$_name" "$_want" "$_code"
            fi
            ;;
        *)
            report_fail "$_name" "$_want" "$_code"
            ;;
    esac
}

# check_error <name> <stderr-needle> <args...>
# A usage/parse error: exit 2, nothing on stdout, and stderr naming
# <stderr-needle> (an empty needle asserts only exit + empty stdout).
check_error() {
    _name=$1
    _needle=$2
    shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    printf 'empty stdout, stderr containing: %s\n' "$_needle" >"$tmp/exp"
    case "$(cat "$tmp/err")" in
        *"$_needle"*)
            if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ]; then
                echo "PASS step4_cases/$_name"
                pass=$((pass + 1))
            else
                report_fail "$_name" 2 "$_code"
            fi
            ;;
        *)
            report_fail "$_name" 2 "$_code"
            ;;
    esac
}

# check_engine_flexible <name> <args...>
# For the two unruled engine modes (see header): pass on either a
# correct search (exit 0, stdout byte-exact against "$tmp/exp") or
# an honest refusal (exit 2, empty stdout, non-empty stderr).
check_engine_flexible() {
    _name=$1
    shift
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 0 ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS step4_cases/$_name"
        pass=$((pass + 1))
    elif [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        echo "PASS step4_cases/$_name"
        pass=$((pass + 1))
    else
        report_fail "$_name" "0-with-exact-stdout-or-2-with-empty-stdout" "$_code"
    fi
}

# --- --help mentions the Step 4 flags ---------------------------------
"$PRG" --help >"$tmp/out" 2>"$tmp/err" </dev/null
code=$?
help_ok=1
for flag in --generate --engine --hyperlink-format --trim; do
    case "$(cat "$tmp/out")" in
        *"$flag"*) ;;
        *) help_ok=0 ;;
    esac
done
printf '%s\n' 'help mentioning every Step 4 flag' >"$tmp/exp"
if [ "$code" -eq 0 ] && [ "$help_ok" -eq 1 ]; then
    echo "PASS step4_cases/help_mentions_step4_flags"
    pass=$((pass + 1))
else
    report_fail help_mentions_step4_flags 0 "$code"
fi

# --- --generate ---------------------------------------------------------
# Generated output goes to stdout, exits 0, and does not search.
# Content is substring-checked only: the exact completion/man text
# is the coordinator's, but it must name this program (not rg),
# use the shell's own completion syntax, list the Step 4 flags so
# completions cannot drift from the binary, and the man page must
# be roff.
check_contains generate_bash_names_program 0 'pirbaba-ripgrep' \
    --generate complete-bash
check_contains generate_bash_lists_trim 0 '--trim' \
    --generate complete-bash
check_contains generate_zsh_compdef 0 '#compdef' \
    --generate complete-zsh
check_contains generate_zsh_lists_engine 0 '--engine' \
    --generate complete-zsh
check_contains generate_fish_complete_line 0 'complete -c pirbaba-ripgrep' \
    --generate complete-fish
check_contains generate_fish_lists_hyperlink 0 '-l hyperlink-format' \
    --generate complete-fish
check_contains generate_man_is_roff 0 '.TH' \
    --generate man
check_contains generate_man_names_program 0 'pirbaba-ripgrep' \
    --generate man
# Roff escapes hyphens (\-\-generate), so check the bare word.
check_contains generate_man_documents_hyperlink 0 'hyperlink' \
    --generate man
check_contains generate_equals_form 0 'complete -c pirbaba-ripgrep' \
    --generate=complete-fish

check_error generate_unknown_kind 'bogus' --generate bogus
check_error generate_missing_arg '' --generate

# --- --engine -----------------------------------------------------------
printf 'a.txt:alpha needle beta\na.txt:needle hay\n' >"$tmp/exp"
check_exact engine_default_searches 0 --engine default 'needle' a.txt
check_exact engine_default_equals_form 0 --engine=default 'needle' a.txt

# Last engine selection wins: a final default searches even after
# an earlier pcre2 selection.
check_exact engine_last_wins_default 0 \
    --engine=pcre2 --engine=default 'needle' a.txt

# Unruled modes: correct search or honest refusal, never a silent
# approximation (see header). Auto gets a subset pattern; pcre2
# gets a lookahead only a real PCRE2 engine can answer.
printf 'a.txt:alpha needle beta\na.txt:needle hay\n' >"$tmp/exp"
check_engine_flexible engine_auto_subset_pattern \
    --engine=auto 'needle' a.txt

printf 'a.txt:needle hay\n' >"$tmp/exp"
check_engine_flexible engine_pcre2_lookahead \
    --engine=pcre2 'needle(?= hay)' a.txt

# An unrecognised engine is a parse error naming the bad value,
# in both argument forms, and stays an error after a valid one.
check_error engine_invalid  'bogus' --engine bogus 'needle' a.txt
check_error engine_invalid_equals 'bogus' --engine=bogus 'needle' a.txt
check_error engine_invalid_after_default 'bogus' \
    --engine=default --engine=bogus 'needle' a.txt
check_error engine_empty_value '' --engine= 'needle' a.txt
check_error engine_missing_arg '' --engine

: >"$tmp/exp"
check_exact engine_default_no_match 1 \
    --engine=default 'zzz_no_such_needle' a.txt

# --- --trim -------------------------------------------------------------
# Baseline first: without --trim, leading whitespace is preserved,
# so the trimmed cases below prove --trim did the work.
printf 'indent.txt:    needle one\nindent.txt:\t needle two\nindent.txt:plain needle\n' \
    >"$tmp/exp"
check_exact trim_baseline_untrimmed 0 'needle' indent.txt

# Spaces and tabs alike are stripped from the front of the line.
printf 'indent.txt:needle one\nindent.txt:needle two\nindent.txt:plain needle\n' \
    >"$tmp/exp"
check_exact trim_strips_leading_whitespace 0 --trim 'needle' indent.txt

printf 'indent.txt:1:needle one\nindent.txt:2:needle two\nindent.txt:3:plain needle\n' \
    >"$tmp/exp"
check_exact trim_keeps_line_numbers 0 --trim -n 'needle' indent.txt

# Context lines are trimmed too, not just matching lines.
printf 'ctx.txt:1:needle head\nctx.txt-2-context tail\n' >"$tmp/exp"
check_exact trim_context_lines 0 --trim -n -A 1 'needle' ctx.txt

# Only the leading run goes: inner and trailing spacing survive.
printf 'spaced.txt:needle  spaced  \n' >"$tmp/exp"
check_exact trim_leading_only 0 --trim 'needle' spaced.txt

printf '   needle stdin\n' | "$PRG" --trim 'needle' \
    >"$tmp/out" 2>"$tmp/err"
code=$?
printf 'needle stdin\n' >"$tmp/exp"
if [ "$code" -eq 0 ] && cmp -s "$tmp/exp" "$tmp/out"; then
    echo "PASS step4_cases/trim_stdin"
    pass=$((pass + 1))
else
    report_fail trim_stdin 0 "$code"
fi

: >"$tmp/exp"
check_exact trim_no_match 1 --trim 'zzz_no_such_needle' indent.txt

# --- --hyperlink-format ---------------------------------------------------
# Acceptance is the pinned contract here: a well-formed format is
# accepted, the search still runs, and the matched text is printed.
# Whether the path comes back OSC-8-wrapped (and with {path}
# expanded relative or absolute) is deliberately not byte-pinned;
# the two semantic pins are the upstream ones below: 'none'
# disables hyperlinks outright, and an unknown {placeholder} is a
# parse error.
check_contains hyperlink_file_format 0 'needle hay' \
    --hyperlink-format 'file://{path}' 'needle' a.txt
check_contains hyperlink_vscode_equals_form 0 'needle hay' \
    --hyperlink-format='vscode://file{path}:{line}:{column}' \
    -n 'needle' a.txt
check_contains hyperlink_default_alias 0 'needle hay' \
    --hyperlink-format default 'needle' a.txt

printf 'a.txt:alpha needle beta\na.txt:needle hay\n' >"$tmp/exp"
check_exact hyperlink_none_plain_output 0 \
    --hyperlink-format none 'needle' a.txt

check_error hyperlink_unknown_placeholder 'bogus' \
    --hyperlink-format 'file://{bogus}' 'needle' a.txt
check_error hyperlink_missing_arg '' --hyperlink-format

# --- summary ------------------------------------------------------------
total=$((pass + fail))
echo "STEP4 CASES $pass/$total"
if [ "$fail" -ne 0 ]; then
    exit 1
fi
exit 0
