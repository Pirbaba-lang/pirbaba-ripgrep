#!/bin/sh
# verify_hyperlink.sh -- Step 6 hyperlink/engine/generate verification.
#
# Distinct from step4_cases.sh (substring acceptance only for these
# three flags) and verify_pcre2.sh (PCRE2 feature semantics): here
# --hyperlink-format output is byte-exact OSC 8, --generate output
# is byte-exact in full, and --engine is pinned as selection /
# precedence / error contract. Stdout is always a file (no TTY),
# so hyperlinks appearing at all also pins "not TTY-gated".
#
# Pinned contract is the current binary (src/main.prr
# hyperlink_validate/hyperlink_write/print_prefix2, apply_value
# kinds 214-216, generate_chhapao), NOT upstream rg parity.
# Known divergences pinned as-is: {path} is the path verbatim as
# given (relative stays relative, ./ kept, no absolutising or
# percent-encoding); {column} is 1 unless --column/-b computed a
# column or the mode is -o/--vimgrep (per-match there); {host}
# and {wslprefix} validate but expand to nothing; aliases are
# default/file=file://{path}, vscode=vscode://file{path}:{line}:
# {column} (no slash after file); only the path prefix is linked
# -- heading path, -I, -c and -l get no OSC 8; a format without
# {path} is rejected with the whole format named as the unknown
# placeholder; --engine=auto selects the builtin engine (it is
# NOT hybrid; only --auto-hybrid-regex sets the PCRE2 bit), and
# -P/--pcre2/--no-pcre2/--auto-hybrid-regex/--no-auto-hybrid-regex
# share that one bit with --engine, last selection wins.
# PCRE2-only patterns (lookahead) are two-valued: exact match
# when libpcre2-8 loads, else exit 2/empty stdout/stderr set --
# never a wrong-engine answer. --generate wins over a pattern,
# paths, -e and --files, but --help/--version/--type-list win
# over --generate, and a later invalid flag still errors.
#
# Usage: PRG=./pirbaba-ripgrep sh scripts/verify_hyperlink.sh [PRG]
# PRG defaults to ./pirbaba-ripgrep (caller's cwd); bare name = PATH.
# Exit: 0 all pass, 1 any fail/binary missing, 2 usage error.
# Last line: VERIFY HYPERLINK <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH NO_COLOR

case "${1:-}" in
    -h|--help) echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_hyperlink.sh [PRG]"; exit 0 ;;
esac
[ "$#" -gt 1 ] && { echo "verify_hyperlink: too many arguments" >&2; exit 2; }
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
case "$PRG" in
    */*) [ -f "$PRG" ] && [ -x "$PRG" ] || { echo "FAIL verify_hyperlink: PRG not executable: $PRG" >&2; echo "VERIFY HYPERLINK 0/1"; exit 1; } ;;
    *) command -v "$PRG" >/dev/null 2>&1 || { echo "FAIL verify_hyperlink: PRG not found: $PRG" >&2; echo "VERIFY HYPERLINK 0/1"; exit 1; } ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-hyperlink.XXXXXX") || { echo "VERIFY HYPERLINK 0/1"; exit 1; }
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$tmp/sub"
# a.txt matches line 1 (cols 7,19) and line 3 (col 4); b.txt line 1.
printf 'alpha needle beta needle\nplain\nzz needle\n' >"$tmp/a.txt"
printf 'needle b\n' >"$tmp/b.txt"
printf 'needle sub\n' >"$tmp/sub/c.txt"
cd "$tmp" || exit 1

pass=0 fail=0
# check <name> <want-exit> <args...>: exp (printf %b) byte-exact, stderr empty.
check() {
    _name=$1 _want=$2; shift 2
    printf '%b' "$exp" >exp.bin
    "$PRG" "$@" >out 2>err </dev/null; _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s err ] && cmp -s exp.bin out; then
        pass=$((pass + 1)); echo "PASS verify_hyperlink/$_name"
    else
        fail=$((fail + 1)); echo "FAIL verify_hyperlink/$_name: exit $_code want $_want"
        echo "--- expected ---"; cat -v exp.bin
        echo "--- stdout ---"; cat -v out
        echo "--- stderr ---"; cat -v err; echo "--- end ---"
    fi
}
# check_err <name> <exact-stderr-or-*> <args...>: exit 2, empty stdout.
check_err() {
    _name=$1 _exp_err=$2; shift 2
    "$PRG" "$@" >out 2>err </dev/null; _code=$?
    printf '%b' "$_exp_err" >exp.bin
    if [ "$_code" -eq 2 ] && [ ! -s out ] && { [ "$_exp_err" = '*' ] && [ -s err ] || cmp -s exp.bin err; }; then
        pass=$((pass + 1)); echo "PASS verify_hyperlink/$_name"
    else
        fail=$((fail + 1)); echo "FAIL verify_hyperlink/$_name: exit $_code want 2"
        echo "--- expected stderr ---"; cat -v exp.bin
        echo "--- stdout ---"; cat -v out
        echo "--- stderr ---"; cat -v err; echo "--- end ---"
    fi
}
# check_flex <name> <args...>: PCRE2-only pattern -- exact stdout
# (exp) at exit 0, or honest refusal exit 2/empty stdout/stderr set.
check_flex() {
    _name=$1; shift
    printf '%b' "$exp" >exp.bin
    "$PRG" "$@" >out 2>err </dev/null; _code=$?
    if { [ "$_code" -eq 0 ] && [ ! -s err ] && cmp -s exp.bin out; } \
        || { [ "$_code" -eq 2 ] && [ ! -s out ] && [ -s err ]; }; then
        pass=$((pass + 1)); echo "PASS verify_hyperlink/$_name"
    else
        fail=$((fail + 1)); echo "FAIL verify_hyperlink/$_name: exit $_code want 0-exact-or-2-refusal"
        echo "--- expected ---"; cat -v exp.bin
        echo "--- stdout ---"; cat -v out
        echo "--- stderr ---"; cat -v err; echo "--- end ---"
    fi
}

# OSC 8 open/close around a label: O<uri><label>C
O='\033]8;;' C='\033]8;;\033\\' T='\033\\'
PLAIN='a.txt:alpha needle beta needle\na.txt:zz needle\n'

# --- hyperlink: aliases, custom template, placeholders -------------
exp="${O}file://a.txt${T}a.txt${C}:alpha needle beta needle\n${O}file://a.txt${T}a.txt${C}:zz needle\n"
check link_default_alias 0 --hyperlink-format default needle a.txt
check link_file_alias_equals 0 --hyperlink-format=file needle a.txt
check link_explicit_file_template 0 --hyperlink-format 'file://{path}' needle a.txt
# vscode alias: {column} is 1 without --column, even at col 7.
exp="${O}vscode://filea.txt:1:1${T}a.txt${C}:1:alpha needle beta needle\n${O}vscode://filea.txt:3:1${T}a.txt${C}:3:zz needle\n"
check link_vscode_alias_column_one 0 --hyperlink-format vscode -n needle a.txt
exp="${O}vscode://filea.txt:1:7${T}a.txt${C}:1:7:alpha needle beta needle\n${O}vscode://filea.txt:3:4${T}a.txt${C}:3:4:zz needle\n"
check link_vscode_with_column 0 --hyperlink-format vscode -n --column needle a.txt
# Repeated placeholders; literal text around them is verbatim.
exp="${O}x/a.txt|a.txt|1|7${T}a.txt${C}:1:7:alpha needle beta needle\n${O}x/a.txt|a.txt|3|4${T}a.txt${C}:3:4:zz needle\n"
check link_custom_repeated 0 --hyperlink-format 'x/{path}|{path}|{line}|{column}' --column needle a.txt
# {host} defaults to system hostname (rg); empty via --hostname-bin
# /bin/true (no output), {wslprefix} expands to nothing on Linux.
exp="${O}xyza.txt${T}a.txt${C}:alpha needle beta needle\n${O}xyza.txt${T}a.txt${C}:zz needle\n"
check link_host_wslprefix_empty 0 --hostname-bin /bin/true --hyperlink-format 'x{host}y{wslprefix}z{path}' needle a.txt
# {path} verbatim: subdir and ./ forms, label identical to URI path.
exp="${O}file://sub/c.txt${T}sub/c.txt${C}:needle sub\n"
check link_subdir_path_verbatim 0 --hyperlink-format default needle sub/c.txt
exp="${O}file://./a.txt${T}./a.txt${C}:alpha needle beta needle\n${O}file://./a.txt${T}./a.txt${C}:zz needle\n"
check link_dot_slash_verbatim 0 --hyperlink-format default needle ./a.txt
# Last format wins, in both directions through none.
exp="$PLAIN"
check link_none_after_format 0 --hyperlink-format default --hyperlink-format none needle a.txt
exp="${O}file://a.txt${T}a.txt${C}:alpha needle beta needle\n${O}file://a.txt${T}a.txt${C}:zz needle\n"
check link_format_after_none 0 --hyperlink-format none --hyperlink-format default needle a.txt
exp="${O}vscode://filea.txt:1:1${T}a.txt${C}:alpha needle beta needle\n${O}vscode://filea.txt:3:1${T}a.txt${C}:zz needle\n"
check link_last_format_wins 0 --hyperlink-format default --hyperlink-format vscode needle a.txt

# --- hyperlink: modes ----------------------------------------------
# Context row: linked with its own line, column 1, '-' separators.
exp="${O}vscode://filea.txt:1:1${T}a.txt${C}:1:alpha needle beta needle\n${O}vscode://filea.txt:2:1${T}a.txt${C}-2-plain\n${O}vscode://filea.txt:3:1${T}a.txt${C}:3:zz needle\n"
check link_context_row 0 --hyperlink-format vscode -n -C1 needle a.txt
# -o and --vimgrep: per-match column without --column.
exp="${O}vscode://filea.txt:1:7${T}a.txt${C}:needle\n${O}vscode://filea.txt:1:19${T}a.txt${C}:needle\n${O}vscode://filea.txt:3:4${T}a.txt${C}:needle\n"
check link_only_matching_per_match_col 0 --hyperlink-format vscode -o needle a.txt
exp="${O}vscode://filea.txt:1:7${T}a.txt${C}:1:7:alpha needle beta needle\n${O}vscode://filea.txt:1:19${T}a.txt${C}:1:19:alpha needle beta needle\n${O}vscode://filea.txt:3:4${T}a.txt${C}:3:4:zz needle\n"
check link_vimgrep_per_match_col 0 --hyperlink-format vscode --vimgrep needle a.txt
exp="${O}vscode://filea.txt:2:1${T}a.txt${C}:plain\n"
check link_invert_row 0 --hyperlink-format vscode -v needle a.txt
# No OSC 8 where there is no path prefix: heading, -I, -c, -l.
exp='a.txt\n1:alpha needle beta needle\n3:zz needle\n'
check link_heading_unlinked 0 --hyperlink-format default --heading -n needle a.txt
exp='alpha needle beta needle\nzz needle\n'
check link_no_filename_unlinked 0 --hyperlink-format default -I needle a.txt
exp='a.txt:2\n'
check link_count_unlinked 0 --hyperlink-format default -c needle a.txt
exp='a.txt\n'
check link_files_with_unlinked 0 --hyperlink-format default -l needle a.txt
# Colour nesting order: OSC-open, ANSI path, reset, OSC-close.
exp="${O}file://a.txt${T}\\033[35ma.txt\\033[0m${C}:alpha \\033[1;31mneedle\\033[0m beta \\033[1;31mneedle\\033[0m\n${O}file://a.txt${T}\\033[35ma.txt\\033[0m${C}:zz \\033[1;31mneedle\\033[0m\n"
check link_colour_nesting 0 --hyperlink-format default --color=always needle a.txt
exp=''
check link_no_match 1 --hyperlink-format default zzzqqq a.txt

# --- hyperlink: validation errors (exact stderr) -------------------
U="pirbaba-ripgrep: unknown hyperlink placeholder '"
check_err link_err_unknown "${U}bogus'\n" --hyperlink-format 'file://{bogus}' needle a.txt
check_err link_err_no_path "${U}file://x'\n" --hyperlink-format 'file://x' needle a.txt
check_err link_err_unclosed "${U}{path'\n" --hyperlink-format '{path' needle a.txt
check_err link_err_stray_close "${U}}'\n" --hyperlink-format '{path}}' needle a.txt
check_err link_err_empty_placeholder "${U}'\n" --hyperlink-format '{}' needle a.txt
check_err link_err_case_sensitive "${U}Path'\n" --hyperlink-format '{Path}' needle a.txt
check_err link_err_alias_case "${U}None'\n" --hyperlink-format None needle a.txt
check_err link_err_empty_value "${U}'\n" --hyperlink-format= needle a.txt
# Next token is consumed as the value even when it looks like a flag.
check_err link_err_value_is_flag "${U}--help'\n" --hyperlink-format --help needle a.txt
check_err link_err_missing_value '*' --hyperlink-format

# --- engine: selection and precedence ------------------------------
exp="$PLAIN"
check engine_auto_subset 0 --engine auto needle a.txt
check engine_default_subset 0 --engine=default needle a.txt
# Subset pattern under pcre2: real PCRE2 or builtin fallback, same bytes.
check engine_pcre2_subset 0 --engine pcre2 needle a.txt
check engine_pcre2_then_default 0 --engine=pcre2 --engine=default needle a.txt
check engine_default_then_auto 0 --engine=default --engine=auto needle a.txt
check engine_short_p_then_default 0 -P --engine=default needle a.txt
check engine_pcre2_then_no_pcre2 0 --engine=pcre2 --no-pcre2 needle a.txt
check engine_hybrid_then_no_hybrid 0 --auto-hybrid-regex --no-auto-hybrid-regex needle a.txt
check engine_hybrid_then_auto 0 --auto-hybrid-regex --engine=auto needle a.txt
exp=''
check engine_auto_no_match 1 --engine=auto zzzqqq a.txt
# PCRE2-only pattern under each PCRE2-selecting spelling: exact or refusal.
exp='a.txt:alpha needle beta needle\n'
check_flex engine_pcre2_lookahead --engine=pcre2 'needle(?= beta)' a.txt
check_flex engine_hybrid_lookahead --auto-hybrid-regex 'needle(?= beta)' a.txt
check_flex engine_auto_then_hybrid_lookahead --engine=auto --auto-hybrid-regex 'needle(?= beta)' a.txt
# auto/default are builtin: same two-valued bound, never wrong rows.
check_flex engine_auto_lookahead_bounded --engine=auto 'needle(?= beta)' a.txt
check_flex engine_pcre2_then_no_pcre2_lookahead --engine=pcre2 --no-pcre2 'needle(?= beta)' a.txt

# --- engine: errors (exact stderr) ---------------------------------
E1="pirbaba-ripgrep: invalid value '"
E2="' for '--engine': expected auto, default or pcre2\n"
check_err engine_err_invalid "${E1}bogus${E2}" --engine bogus needle a.txt
check_err engine_err_case "${E1}AUTO${E2}" --engine=AUTO needle a.txt
check_err engine_err_empty "${E1}${E2}" --engine= needle a.txt
check_err engine_err_trailing_junk "${E1}auto=extra${E2}" --engine=auto=extra needle a.txt
check_err engine_err_value_is_flag "${E1}--help${E2}" --engine --help needle a.txt
check_err engine_err_missing_value '*' --engine
check_err engine_err_no_abbrev '*' --eng auto needle a.txt

# --- generate: byte-exact full output ------------------------------
cat >exp_bash.txt <<'EOF'
_pirbaba_ripgrep() {
  local cur; cur=${COMP_WORDS[COMP_CWORD]}
  COMPREPLY=( $(compgen -W "--help --version --line-number --ignore-case --smart-case --fixed-strings --count --files-with-matches --word-regexp --line-regexp --invert-match --only-matching --hidden --no-ignore --follow --json --column --byte-offset --files --multiline --pcre2 --stats --heading --vimgrep --quiet --trim --engine --generate --hyperlink-format --threads --type --type-not --type-list --replace --regexp --file --glob --iglob --sort --sortr --color --colors --max-count --max-depth --max-columns --encoding --pre --search-zip --text --binary --crlf --null --context --after-context --before-context" -- "$cur") )
}
complete -F _pirbaba_ripgrep pirbaba-ripgrep prg
EOF
cat >exp_zsh.txt <<'EOF'
#compdef pirbaba-ripgrep prg
_arguments "--help[show help]" "--version[show version]" "--engine[engine]:engine:(auto default pcre2)" "--generate[generate]:kind:(complete-bash complete-zsh complete-fish man)" "--hyperlink-format[format]:format:" "--trim[trim leading whitespace]" "*:path:_files"
EOF
cat >exp_fish.txt <<'EOF'
complete -c pirbaba-ripgrep -l help -d "Show help"
complete -c pirbaba-ripgrep -l engine -r -a "auto default pcre2" -d "Regex engine"
complete -c pirbaba-ripgrep -l generate -r -a "complete-bash complete-zsh complete-fish man" -d "Generate completion or man page"
complete -c pirbaba-ripgrep -l trim -d "Trim leading whitespace"
complete -c pirbaba-ripgrep -l hyperlink-format -r -d "Hyperlink format"
EOF
cat >exp_man.txt <<'EOF'
.TH PIRBABA-RIPGREP 1
.SH NAME
pirbaba-ripgrep \- ripgrep clone in Pirbaba Banglish
.SH SYNOPSIS
.B pirbaba-ripgrep [OPTIONS] PATTERN [PATH...]
.SH OPTIONS
See --help. Step 4 adds --engine, --generate, --hyperlink-format and real --trim.
.SH EXIT STATUS
0 match, 1 no match, 2 error.
EOF
# check_file <name> <expected-file> <args...>: exit 0, byte-exact, stderr empty.
check_file() {
    _name=$1 _file=$2; shift 2
    "$PRG" "$@" >out 2>err </dev/null; _code=$?
    if [ "$_code" -eq 0 ] && [ ! -s err ] && cmp -s "$_file" out; then
        pass=$((pass + 1)); echo "PASS verify_hyperlink/$_name"
    else
        fail=$((fail + 1)); echo "FAIL verify_hyperlink/$_name: exit $_code want 0"
        echo "--- expected ---"; cat -v "$_file"
        echo "--- stdout ---"; cat -v out
        echo "--- stderr ---"; cat -v err; echo "--- end ---"
    fi
}
check_file generate_bash_exact exp_bash.txt --generate complete-bash
check_file generate_zsh_exact exp_zsh.txt --generate complete-zsh
check_file generate_fish_exact exp_fish.txt --generate=complete-fish
check_file generate_man_exact exp_man.txt --generate man
check_file generate_last_wins exp_fish.txt --generate man --generate complete-fish
# Generate wins over pattern/paths, -e and --files (no search runs).
check_file generate_ignores_pattern_path exp_man.txt --generate man needle a.txt
check_file generate_ignores_regexp exp_man.txt -e needle --generate man a.txt
check_file generate_ignores_files exp_man.txt --files --generate man
# --help/--version/--type-list win over --generate, either order.
exp='pirbaba-ripgrep 0.15.1 (0.13.1 re-pin)\n'
check generate_version_wins_after 0 --generate man --version
check generate_version_wins_before 0 --version --generate man
"$PRG" --generate man --help >out 2>err </dev/null; _code=$?
if [ "$_code" -eq 0 ] && [ ! -s err ] && grep -q -- '--hyperlink-format' out && ! grep -q '^\.TH' out; then
    pass=$((pass + 1)); echo "PASS verify_hyperlink/generate_help_wins"
else
    fail=$((fail + 1)); echo "FAIL verify_hyperlink/generate_help_wins: exit $_code"
    cat -v out; cat -v err
fi
"$PRG" --generate man --type-list >out 2>err </dev/null; _code=$?
if [ "$_code" -eq 0 ] && [ ! -s err ] && [ -s out ] && ! grep -q '^\.TH' out; then
    pass=$((pass + 1)); echo "PASS verify_hyperlink/generate_type_list_wins"
else
    fail=$((fail + 1)); echo "FAIL verify_hyperlink/generate_type_list_wins: exit $_code"
    cat -v out; cat -v err
fi
# After the pattern, --generate is a path, not a flag.
check_err generate_after_pattern_is_path '*' needle --generate
exp=''
check generate_after_dashdash_is_pattern 1 -- --generate a.txt

# --- generate: errors (exact stderr) -------------------------------
G2="' for '--generate': expected complete-bash, complete-zsh, complete-fish or man\n"
check_err generate_err_invalid "${E1}bogus${G2}" --generate bogus
check_err generate_err_case "${E1}Man${G2}" --generate=Man
check_err generate_err_empty "${E1}${G2}" --generate=
check_err generate_err_value_is_flag "${E1}--help${G2}" --generate --help
check_err generate_err_missing_value '*' --generate
# A later invalid flag still errors; generate does not short-circuit parse.
check_err generate_err_later_bad_engine "${E1}bogus${E2}" --generate man --engine bogus
check_err generate_err_later_bad_link "${U}bogus'\n" --generate man --hyperlink-format '{bogus}'

echo "VERIFY HYPERLINK $pass/$((pass + fail))"
[ "$fail" -eq 0 ]
