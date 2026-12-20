#!/bin/sh
# verify_config.sh -- Step 6 config-file/env verification:
# RIPGREP_CONFIG_PATH line parsing and precedence in depth.
# Distinct from verify_env_tty.sh (basic applied/CLI-wins/
# --no-config/missing/invalid/empty/relative + colour) and
# from src/config_file.prr (the rg-oracle model, not wired
# into main): this pins src/main.prr load_config as built,
# byte-exact stdout + exit + stderr emptiness per case.
#
# Pinned main contract, incl. divergences from rg 14.1.0 /
# the model (do not "fix" expectations to rg without also
# changing main): one LF line = one token, only a single
# trailing CR is stripped, NO whitespace trim (leading
# space/tab, indented comment, BOM or a quoted flag is a
# positional token; trailing space/tab/inline comment makes
# the flag unknown, exit 2); a positional token or "--" in
# config silently stops config parsing (later lines, even
# invalid ones, never apply; "--" as last line errors);
# config --help/--version is swallowed and the CLI search
# runs, but a bad/missing config beats CLI --help/--version
# (config loads first, exit 2, no help text); any exact
# "--no-config" anywhere in argv disables config, even as
# a flag value or after "--" (rg/model: only as a flag);
# a directory as config reads as empty (rg: warning);
# config errors are exit 2 with empty stdout, not rg's
# warn-and-continue; caps are silent: 1024 tokens and
# 256 KiB read, the rest is dropped. No default config
# location is read (HOME/XDG ripgreprc ignored), the env
# value is used verbatim (no trim, no ~ expansion, spaces
# and even a newline in the filename work).
#
# Usage: PRG=./pirbaba-ripgrep sh scripts/verify_config.sh
#    or: sh scripts/verify_config.sh [/path/to/binary]
# Exit: 0 all pass, 1 any fail/binary missing, 2 usage.
# Last line: VERIFY CONFIG <passed>/<total> skip=<n>
# (skip only for the unreadable-file case under root).

set -u
unset RIPGREP_CONFIG_PATH NO_COLOR

case "${1:-}" in
    -h|--help) echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_config.sh [PRG]"; exit 0 ;;
esac
[ "$#" -gt 1 ] && { echo "verify_config: too many arguments" >&2; exit 2; }
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
case "$PRG" in
    */*) [ -f "$PRG" ] && [ -x "$PRG" ] || { echo "FAIL verify_config: PRG not executable: $PRG" >&2; echo "VERIFY CONFIG 0/1 skip=0"; exit 1; } ;;
    *) command -v "$PRG" >/dev/null 2>&1 || { echo "FAIL verify_config: PRG not found: $PRG" >&2; echo "VERIFY CONFIG 0/1 skip=0"; exit 1; } ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-config.XXXXXX") || { echo "VERIFY CONFIG 0/1 skip=0"; exit 1; }
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'chmod -R u+rwX "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || exit 1

mkdir -p sub tree home/.config/ripgrep
printf 'alpha needle\nbeta NEEDLE\ngamma needle\n' >a.txt
printf 'delta\n' >b.txt
printf 'needle sub\n' >sub/c.txt
printf -- '--no-config literal\n' >d.txt
printf 'needle x\n' >tree/x.txt
printf 'needle y\n' >tree/y.md
# Decoy default-location configs: must never be read.
printf -- '--ignore-case\n' >home/.ripgreprc
printf -- '--ignore-case\n' >home/.config/ripgrep/ripgreprc
printf -- '--ignore-case\n' >home/.config/ripgreprc

# Config fixtures (cfg <name> <printf-%b content>).
cfg() { printf '%b' "$2" >"$1"; }
cfg cfg_i        '--ignore-case\n'
cfg cfg_crlf     '--ignore-case\r\n--line-number\r\n'
cfg cfg_noeol    '--ignore-case'
cfg cfg_cr_only  '--ignore-case\r--line-number\r'
cfg cfg_crcr     '--ignore-case\r\r\n'
cfg cfg_lead     ' --ignore-case\n--line-number\n'
cfg cfg_trail    '--ignore-case \n'
cfg cfg_trail_tab '--ignore-case\t\n'
cfg cfg_spaceblk ' \n--ignore-case\n'
cfg cfg_tabblk   '\t\n--ignore-case\n'
cfg cfg_indcom   ' # note\n--ignore-case\n'
cfg cfg_hashflag '#--line-number\n\n--ignore-case\n'
cfg cfg_inline   '--ignore-case # note\n'
cfg cfg_twoline  '--ignore-case --line-number\n'
cfg cfg_quoted   "'--ignore-case'\n--line-number\n"
cfg cfg_bom      '\357\273\277--ignore-case\n--line-number\n'
cfg cfg_nul      '--ignore-case\000\n'
cfg cfg_pos      'needle\n--ignore-case\n'
cfg cfg_pos_bad  '--ignore-case\nneedle\n--bogus-flag-xyz\n'
cfg cfg_dd_bad   '--\n--bogus-flag-xyz\n'
cfg cfg_dd_last  '--ignore-case\n--\n'
cfg cfg_dash     '-\n--ignore-case\n'
cfg cfg_empty    ''
cfg cfg_comments '# one\n\n#two\n'
cfg cfg_max_next '--max-count\n1\n'
cfg cfg_max_snext '-m\n1\n'
cfg cfg_max_att  '-m1\n'
cfg cfg_max_eq   '-m=1\n'
cfg cfg_max_blank '--max-count\n\n1\n'
cfg cfg_max_com  '--max-count\n# one please\n1\n'
cfg cfg_max_none '--max-count\n'
cfg cfg_max_bad  '--max-count\nx\n'
cfg cfg_glob_next '-g\n*.txt\n'
cfg cfg_e_nc     '-e\n--no-config\n--line-number\n'
cfg cfg_cluster  '-in\n'
cfg cfg_clusterval '-im1\n'
cfg cfg_i_then_s '--ignore-case\n--case-sensitive\n'
cfg cfg_s_then_i '--case-sensitive\n--ignore-case\n'
cfg cfg_m21      '--max-count=2\n--max-count=1\n'
cfg cfg_m12      '--max-count=1\n--max-count=2\n'
cfg cfg_count    '-c\n'
cfg cfg_list     '-l\n'
cfg cfg_e_alpha  '-e\nalpha\n'
cfg cfg_files    '--files\n'
cfg cfg_nc_inside '--no-config\n--ignore-case\n'
cfg cfg_help     '--help\n--ignore-case\n'
cfg cfg_version  '--version\n--ignore-case\n'
cfg cfg_bad      '--bogus-flag-xyz\n'
cfg cfg_num      '--line-number\n'
cfg cfg_m1       '--max-count=1\n'
printf -- '--ignore-case\n' >'my cfg'
printf -- '--ignore-case\n' >"$(printf 'cfg\nnl')"
ln -s cfg_i cfg_link
ln -s no-such-target cfg_dangling
cfg cfg_unread   '--ignore-case\n'
chmod 000 cfg_unread
# Token cap: 1024 tokens kept, 1025th dropped (and boundary).
awk 'BEGIN{for(i=0;i<1024;i++)print "--line-number"; print "--ignore-case"}' >cfg_cap_over
awk 'BEGIN{for(i=0;i<1023;i++)print "--line-number"; print "--ignore-case"}' >cfg_cap_edge
# Byte cap: 256 KiB read; flag after a >256 KiB comment drops.
awk 'BEGIN{printf "#"; for(i=0;i<262144;i++)printf "x"; printf "\n--ignore-case\n"}' >cfg_bytecap

pass=0 fail=0 skip=0
ALL='a.txt:alpha needle\na.txt:beta NEEDLE\na.txt:gamma needle\n'
ALLN='a.txt:1:alpha needle\na.txt:2:beta NEEDLE\na.txt:3:gamma needle\n'
BETA='a.txt:beta NEEDLE\n'
LOW='a.txt:alpha needle\na.txt:gamma needle\n'

# judge <name> <exit> <exp-stdout|*> <err:empty|nonempty>
judge() {
    _why=""
    [ "$_code" -eq "$2" ] || _why="$_why exit=$_code,want=$2"
    if [ "$3" = '*' ]; then
        [ -s out ] || _why="$_why stdout-empty"
    else
        printf '%b' "$3" >exp
        cmp -s exp out || _why="$_why stdout-differs"
    fi
    [ "$4" = empty ] && [ -s err ] && _why="$_why stderr-nonempty"
    [ "$4" = nonempty ] && [ ! -s err ] && _why="$_why stderr-empty"
    if [ -z "$_why" ]; then
        echo "PASS verify_config/$1"; pass=$((pass + 1))
    else
        echo "FAIL verify_config/$1:$_why"
        echo "--- actual stdout ---"; cat -v out
        echo "--- actual stderr ---"; cat -v err; echo "--- end ---"
        fail=$((fail + 1))
    fi
}
# check <name> <exit> <exp> <err> <cfg|@unset> <args...>
# HOME/XDG point at the decoy tree; TERM pinned, NO_COLOR off.
check() {
    _name=$1; _want=$2; _exp=$3; _err=$4; _cfg=$5; shift 5
    if [ "$_cfg" = @unset ]; then
        env -u RIPGREP_CONFIG_PATH -u NO_COLOR HOME="$tmp/home" \
            XDG_CONFIG_HOME="$tmp/home/.config" TERM=xterm \
            "$PRG" "$@" >out 2>err </dev/null
    else
        env -u NO_COLOR HOME="$tmp/home" \
            XDG_CONFIG_HOME="$tmp/home/.config" TERM=xterm \
            RIPGREP_CONFIG_PATH="$_cfg" \
            "$PRG" "$@" >out 2>err </dev/null
    fi
    _code=$?
    judge "$_name" "$_want" "$_exp" "$_err"
}
# check_stdin <name> <exit> <exp> <err> <cfg> <input> <args...>
check_stdin() {
    _name=$1; _want=$2; _exp=$3; _err=$4; _cfg=$5; _in=$6; shift 6
    printf '%b' "$_in" | env -u NO_COLOR HOME="$tmp/home" \
        XDG_CONFIG_HOME="$tmp/home/.config" TERM=xterm \
        RIPGREP_CONFIG_PATH="$_cfg" "$PRG" "$@" >out 2>err
    _code=$?
    judge "$_name" "$_want" "$_exp" "$_err"
}

# --- line parsing: endings, whitespace, comments -------------
check crlf_both_flags      0 "$ALLN" empty cfg_crlf    NEEDLE a.txt
check no_final_newline     0 "$ALL"  empty cfg_noeol   NEEDLE a.txt
check cr_only_one_token    2 ''      nonempty cfg_cr_only NEEDLE a.txt
check double_cr_unknown    2 ''      nonempty cfg_crcr  NEEDLE a.txt
check leading_space_stops  0 "$BETA" empty cfg_lead    NEEDLE a.txt
check trailing_space_error 2 ''      nonempty cfg_trail NEEDLE a.txt
check trailing_tab_error   2 ''      nonempty cfg_trail_tab NEEDLE a.txt
check space_blank_stops    0 "$BETA" empty cfg_spaceblk NEEDLE a.txt
check tab_blank_stops      0 "$BETA" empty cfg_tabblk  NEEDLE a.txt
check indented_comment_stops 0 "$BETA" empty cfg_indcom NEEDLE a.txt
check hash_flag_is_comment 0 "$ALL"  empty cfg_hashflag NEEDLE a.txt
check inline_comment_error 2 ''      nonempty cfg_inline NEEDLE a.txt
check two_flags_one_line   2 ''      nonempty cfg_twoline NEEDLE a.txt
check quoted_flag_positional 0 "$BETA" empty cfg_quoted NEEDLE a.txt
check bom_positional_stops 0 "$BETA" empty cfg_bom     NEEDLE a.txt
check nul_in_line_error    2 ''      nonempty cfg_nul   NEEDLE a.txt
check positional_stops     0 "$BETA" empty cfg_pos     NEEDLE a.txt
check positional_shields_bad 0 "$ALL" empty cfg_pos_bad NEEDLE a.txt
check dashdash_shields_bad 0 "$LOW"  empty cfg_dd_bad  needle a.txt
check dashdash_last_error  2 ''      nonempty cfg_dd_last NEEDLE a.txt
check dash_alone_stops     0 "$BETA" empty cfg_dash    NEEDLE a.txt
check empty_config         0 "$BETA" empty cfg_empty   NEEDLE a.txt
check comments_only        0 "$BETA" empty cfg_comments NEEDLE a.txt

# --- value flags: next line / attached / = / clusters --------
check long_value_next_line 0 'a.txt:alpha needle\n' empty cfg_max_next needle a.txt
check short_value_next_line 0 'a.txt:alpha needle\n' empty cfg_max_snext needle a.txt
check short_attached_value 0 'a.txt:alpha needle\n' empty cfg_max_att needle a.txt
check short_eq_value       0 'a.txt:alpha needle\n' empty cfg_max_eq needle a.txt
check blank_between_flag_value 0 'a.txt:alpha needle\n' empty cfg_max_blank needle a.txt
check comment_between_flag_value 0 'a.txt:alpha needle\n' empty cfg_max_com needle a.txt
check missing_value_eof    2 '' nonempty cfg_max_none needle a.txt
check bad_value_next_line  2 '' nonempty cfg_max_bad  needle a.txt
check glob_value_next_line 0 'tree/x.txt:needle x\n' empty cfg_glob_next needle tree
check value_is_no_config   0 'd.txt:1:--no-config literal\n' empty cfg_e_nc d.txt
check short_cluster        0 "$ALLN" empty cfg_cluster NEEDLE a.txt
check cluster_value_tail   0 'a.txt:alpha needle\n' empty cfg_clusterval NEEDLE a.txt

# --- order: within config, then CLI over config --------------
check config_last_bool_i_s 0 "$BETA" empty cfg_i_then_s NEEDLE a.txt
check config_last_bool_s_i 0 "$ALL"  empty cfg_s_then_i NEEDLE a.txt
check config_last_scalar_21 0 'a.txt:alpha needle\n' empty cfg_m21 needle a.txt
check config_last_scalar_12 0 "$LOW" empty cfg_m12    needle a.txt
check cli_negates_config_i 0 "$BETA" empty cfg_i --case-sensitive NEEDLE a.txt
check cli_scalar_overrides 0 "$LOW"  empty cfg_m1 -m 2 needle a.txt
check config_count_cli_list 0 'a.txt\n' empty cfg_count -l needle a.txt b.txt
check config_list_cli_count 0 'a.txt:2\n' empty cfg_list -c needle a.txt b.txt
check config_e_plus_cli_e  0 'a.txt:alpha needle\na.txt:gamma needle\n' \
    empty cfg_e_alpha -e gamma a.txt
check config_files_mode    0 'sub/c.txt\n' empty cfg_files sub
check config_no_config_inside 0 "$ALL" empty cfg_nc_inside NEEDLE a.txt
check_stdin config_applies_stdin 0 'x NEEDLE\ny needle\n' empty cfg_i \
    'x NEEDLE\ny needle\nz\n' needle

# --- help/version interaction --------------------------------
check config_help_swallowed 0 "$BETA" empty cfg_help    NEEDLE a.txt
check config_version_swallowed 0 "$BETA" empty cfg_version NEEDLE a.txt
check bad_config_beats_cli_help 2 '' nonempty cfg_bad   --help
check missing_config_beats_cli_version 2 '' nonempty no-such-cfg --version
check valid_config_cli_help 0 '*' empty cfg_i --help
check no_config_help_missing_cfg 0 '*' empty no-such-cfg --no-config --help

# --- --no-config scan: exact token, anywhere -----------------
check nc_as_replace_value_skips 0 'a.txt:beta --no-config\n' empty cfg_i \
    --replace --no-config NEEDLE a.txt
check nc_after_dashdash_skips 0 'd.txt:--no-config literal\n' empty cfg_num \
    -- --no-config d.txt
check nc_eq_value_error    2 '' nonempty cfg_i --no-config=x NEEDLE a.txt

# --- env value / path handling -------------------------------
check env_unset_no_default_config 0 "$BETA" empty @unset NEEDLE a.txt
check env_leading_space_path 2 '' nonempty ' cfg_i' NEEDLE a.txt
check env_tilde_not_expanded 2 '' nonempty '~/cfg_i' NEEDLE a.txt
check env_path_with_spaces 0 "$ALL" empty 'my cfg' NEEDLE a.txt
check env_path_with_newline 0 "$ALL" empty "$(printf 'cfg\nnl')" NEEDLE a.txt
check env_symlink_config   0 "$ALL" empty cfg_link NEEDLE a.txt
check env_dangling_symlink 2 '' nonempty cfg_dangling NEEDLE a.txt
check env_dir_is_empty_config 0 "$LOW" empty "$tmp" needle a.txt
check env_dotdot_path      0 "$ALL" empty sub/../cfg_i NEEDLE a.txt
if [ -r cfg_unread ]; then
    echo "SKIP verify_config/env_unreadable_config: readable despite chmod 000 (root?)"
    skip=$((skip + 1))
else
    check env_unreadable_config 2 '' nonempty cfg_unread NEEDLE a.txt
fi
# Wrong env names are not consulted.
env -u RIPGREP_CONFIG_PATH -u NO_COLOR HOME="$tmp/home" TERM=xterm \
    PRG_CONFIG_PATH=cfg_i RIPGREP_CONFIG=cfg_i \
    "$PRG" NEEDLE a.txt >out 2>err </dev/null; _code=$?
judge wrong_env_names_ignored 0 "$BETA" empty

# --- silent caps ---------------------------------------------
check token_cap_1025th_dropped 0 'a.txt:2:beta NEEDLE\n' empty cfg_cap_over NEEDLE a.txt
check token_cap_1024th_applied 0 "$ALLN" empty cfg_cap_edge NEEDLE a.txt
check byte_cap_drops_flag  0 "$BETA" empty cfg_bytecap NEEDLE a.txt

echo "VERIFY CONFIG $pass/$((pass + fail)) skip=$skip"
[ "$fail" -eq 0 ] || exit 1
exit 0
