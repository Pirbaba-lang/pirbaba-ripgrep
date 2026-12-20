#!/usr/bin/env bash
# verify_color.sh -- Step 6 colour/heading/vimgrep verification.
#
# Distinct from step3_cases.sh (ESC/substring presence only),
# verify_env_tty.sh (auto/NO_COLOR/TERM/config on pipe+PTY) and
# verify_stdin.sh (stdin labels): here stdout is always a file
# and every case is byte-exact, so the exact ANSI sequences,
# heading group layout (blank line between groups, none before
# the first or after the last, no-match files contribute
# nothing) and vimgrep row shape (one path:line:col:text row
# per match, whole line repeated) are pinned, including their
# interactions with -n/-o/-v/-c/-l/-r/-C/-I/-N/-b/-m.
#
# Pinned contract is the current binary (src/main.prr
# print_prefix2/print_line/print_only), NOT all upstream rg
# parity. Known divergences pinned as-is: colour is emitted as
# single sequences (ESC[1;31m match, ESC[35m path prefix,
# ESC[1;35m heading path, ESC[32m line number, ESC[0m reset;
# column/byte-offset uncoloured); one shared bold slot, so
# --colors '<any>:style:nobold' un-bolds match AND heading;
# --colors accepts only match/path/line fg names + bold/nobold
# (no bg/none/column/RGB); -r replacement text and -c/-l
# summaries are uncoloured (path prefix coloured, Step 7); a single explicit file still gets a heading and
# --heading -I still prints it; --vimgrep --heading keeps the
# heading (upstream: vimgrep wins); vimgrep colour recolours
# every match on the repeated line (upstream: only the row's
# match) and vimgrep -b prints the line-start byte offset
# (upstream: the match offset). Filename prefix is always
# printed for explicit files, as elsewhere in this repo.
#
# Usage: PRG=./pirbaba-ripgrep bash scripts/verify_color.sh
# Env: PRG (default ./pirbaba-ripgrep); a positional arg
# overrides it. Missing/non-executable PRG is a FAIL. Prints
# PASS/FAIL counts; exit non-zero on any failure. Every case
# also requires empty stderr (errors: exit 2, empty stdout,
# non-empty stderr). RIPGREP_CONFIG_PATH/NO_COLOR are unset so
# a caller's env cannot change what is measured.

set -u
unset RIPGREP_CONFIG_PATH NO_COLOR

PRG="${1:-${PRG:-./pirbaba-ripgrep}}"
pass=0 fail=0
runnable() { case "$1" in */*) [ -f "$1" ] && [ -x "$1" ] ;; *) command -v "$1" >/dev/null 2>&1 ;; esac; }
case "$PRG" in */*) case "$PRG" in /*) ;; *) PRG="$PWD/${PRG#./}" ;; esac ;; esac

if ! runnable "$PRG"; then
    echo "FAIL verify_color: PRG not executable: $PRG" >&2
    echo "verify_color: PASS 0 FAIL 1"
    exit 1
fi

tmp="$(mktemp -d)" || { echo "verify_color: PASS 0 FAIL 1"; exit 1; }
tmp="$(CDPATH= cd -- "$tmp" && pwd)" || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || exit 1

# a.txt: matches line 1 (cols 7,19) and line 3 (col 4);
# line 3 starts at byte 31. b.txt: match line 1 col 1.
printf 'alpha needle beta needle\nplain\nzz needle\n' >a.txt
printf 'needle b\nnone\n' >b.txt
printf 'x\n' >none.txt
printf '\303\251\303\251 needle x\n' >uni.txt
printf '\tneedle\n' >tab.txt

# check <name> <want-exit> <args...>: expected stdout byte-exact
# in exp (printf %b escapes), stderr empty, stdin /dev/null.
check() {
    local name=$1 want=$2 code
    shift 2
    printf '%b' "$exp" >exp.bin
    "$PRG" "$@" >out 2>err </dev/null; code=$?
    if [ "$code" -eq "$want" ] && [ ! -s err ] && cmp -s exp.bin out; then
        pass=$((pass + 1)); echo "PASS verify_color/$name"
    else
        fail=$((fail + 1))
        echo "FAIL verify_color/$name: exit $code want $want"
        echo "--- expected ---"; cat -v exp.bin
        echo "--- stdout ---"; cat -v out
        echo "--- stderr ---"; cat -v err
        echo "--- end ---"
    fi
}
# check_err <name> <args...>: exit 2, empty stdout, stderr set.
check_err() {
    local name=$1 code
    shift
    "$PRG" "$@" >out 2>err </dev/null; code=$?
    if [ "$code" -eq 2 ] && [ ! -s out ] && [ -s err ]; then
        pass=$((pass + 1)); echo "PASS verify_color/$name"
    else
        fail=$((fail + 1))
        echo "FAIL verify_color/$name: exit $code want 2"
        echo "--- stdout ---"; cat -v out
        echo "--- stderr ---"; cat -v err
        echo "--- end ---"
    fi
}

R='\033[0m' M='\033[1;31m' P='\033[35m' L='\033[32m' H='\033[1;35m'
A1="alpha ${M}needle${R} beta ${M}needle${R}"
A3="zz ${M}needle${R}"
PA="${P}a.txt${R}" PB="${P}b.txt${R}"
HA="${H}a.txt${R}" HB="${H}b.txt${R}"
PLAIN_A='a.txt:alpha needle beta needle\na.txt:zz needle\n'

# --- --color: exact sequences, forms, last-wins -------------------
exp="${PA}:${A1}\n${PA}:${A3}\n"
check color_always_exact 0 --color=always needle a.txt
check color_ansi_separate_form 0 --color ansi needle a.txt
exp="${PA}:${L}1${R}:${A1}\n${PA}:${L}3${R}:${A3}\n"
check color_always_line_number 0 --color=always -n needle a.txt
exp="$PLAIN_A"
check color_never_after_always 0 --color=always --color=never needle a.txt
check color_colors_without_always_plain 0 --colors match:fg:green needle a.txt
exp="${PA}:${A1}\n${PA}:${A3}\n"
check color_always_after_never 0 --color=never --color=always needle a.txt
exp=''
check color_no_match_empty 1 --color=always zzzqqq a.txt

# --- --colors: fg targets, bold slot, last-wins -------------------
G='\033[1;32m'
exp="${PA}:alpha ${G}needle${R} beta ${G}needle${R}\n${PA}:zz ${G}needle${R}\n"
check colors_match_fg_green 0 --color=always --colors match:fg:green needle a.txt
check colors_equals_form 0 --colors=match:fg:green --color=always needle a.txt
exp="\033[36ma.txt${R}:\033[33m1${R}:${A1}\n\033[36ma.txt${R}:\033[33m3${R}:${A3}\n"
check colors_path_and_line_fg 0 --color=always --colors path:fg:cyan \
    --colors line:fg:yellow -n needle a.txt
exp="${PA}:alpha \033[1;34mneedle${R} beta \033[1;34mneedle${R}\n${PA}:zz \033[1;34mneedle${R}\n"
check colors_last_wins 0 --color=always --colors match:fg:green \
    --colors match:fg:blue needle a.txt
exp="${PA}:alpha \033[31mneedle${R} beta \033[31mneedle${R}\n${PA}:zz \033[31mneedle${R}\n"
check colors_match_nobold 0 --color=always --colors match:style:nobold needle a.txt
# Shared bold slot: path nobold also un-bolds heading and match.
exp="${PA}\n${L}1${R}:alpha \033[31mneedle${R} beta \033[31mneedle${R}\n${L}3${R}:zz \033[31mneedle${R}\n"
check colors_shared_bold_slot 0 --color=always --colors path:style:nobold \
    --heading -n needle a.txt

# --- colour in other modes -----------------------------------------
exp="${PA}:${M}needle${R}\n${PA}:${M}needle${R}\n${PA}:${M}needle${R}\n"
check color_only_matching 0 --color=always -o needle a.txt
exp="${PA}:${L}1${R}:${A1}\n${PA}-${L}2${R}-plain\n${PA}:${L}3${R}:${A3}\n"
check color_context_line_uncoloured_body 0 --color=always -n -C1 needle a.txt
exp="${PA}:plain\n"
check color_invert_path_only 0 --color=always -v needle a.txt
exp="${PA}:alpha FOUND beta FOUND\n${PA}:zz FOUND\n"
check color_replace_path_coloured 0 --color=always -r FOUND needle a.txt
exp='a.txt:2\n'
check color_count_plain 0 --color=always -c needle a.txt
exp='a.txt\n'
check color_files_with_plain 0 --color=always -l needle a.txt
exp="${PA}:${L}1${R}:7:${A1}\n${PA}:${L}3${R}:4:${A3}\n"
check color_column_uncoloured 0 --color=always -n --column needle a.txt

# --- --heading: grouping, blank lines, precedence ------------------
exp='a.txt\n1:alpha needle beta needle\n3:zz needle\n\nb.txt\n1:needle b\n'
check heading_multi_blank_between 0 --heading -n needle a.txt b.txt
check heading_no_match_file_between 0 --heading -n needle a.txt none.txt b.txt
exp='a.txt\nalpha needle beta needle\nzz needle\n\nb.txt\nneedle b\n'
check heading_without_line_number 0 --heading needle a.txt b.txt
exp='a.txt\n1:alpha needle beta needle\n3:zz needle\n'
check heading_single_file_still_headed 0 --heading -n needle a.txt
check heading_with_filename_same 0 --heading -H -n needle a.txt
check heading_no_filename_still_headed 0 --heading -I -n needle a.txt
exp='a.txt:1:alpha needle beta needle\na.txt:3:zz needle\n'
check heading_then_no_heading 0 --heading --no-heading -n needle a.txt
exp='a.txt\n1:alpha needle beta needle\n3:zz needle\n\nb.txt\n1:needle b\n'
check no_heading_then_heading 0 --no-heading --heading -n needle a.txt b.txt
exp='a.txt\n1:alpha needle beta needle\n2-plain\n3:zz needle\n\nb.txt\n1:needle b\n2-none\n'
check heading_context_no_dash_separator 0 --heading -n -C1 needle a.txt b.txt
exp='a.txt\nneedle\nneedle\nneedle\n'
check heading_only_matching 0 --heading -o needle a.txt
exp='a.txt\n1:7:alpha needle beta needle\n3:4:zz needle\n'
check heading_line_and_column 0 --heading -n --column needle a.txt
exp='a.txt:2\nb.txt:1\n'
check heading_count_unaffected 0 --heading -c needle a.txt b.txt
exp='a.txt\nb.txt\n'
check heading_files_with_unaffected 0 --heading -l needle a.txt b.txt
exp=''
check heading_no_match 1 --heading -n zzzqqq a.txt b.txt
exp="${HA}\n${L}1${R}:${A1}\n${L}3${R}:${A3}\n\n${HB}\n${L}1${R}:${M}needle${R} b\n"
check heading_colour_exact 0 --color=always --heading -n needle a.txt b.txt
exp="\033[1;36ma.txt${R}\n${L}1${R}:${A1}\n${L}3${R}:${A3}\n"
check heading_colors_path_fg 0 --color=always --colors path:fg:cyan \
    --heading -n needle a.txt

# --- --vimgrep: per-match rows and interactions --------------------
exp='a.txt:1:7:alpha needle beta needle\na.txt:1:19:alpha needle beta needle\na.txt:3:4:zz needle\nb.txt:1:1:needle b\n'
check vimgrep_multi_per_match 0 --vimgrep needle a.txt b.txt
exp='a.txt:1:7:alpha needle beta needle\na.txt:1:19:alpha needle beta needle\na.txt-2-plain\na.txt:3:4:zz needle\n'
check vimgrep_context_row 0 --vimgrep -C1 needle a.txt
exp='a.txt\n1:7:alpha needle beta needle\n1:19:alpha needle beta needle\n3:4:zz needle\n\nb.txt\n1:1:needle b\n'
check vimgrep_heading_kept 0 --vimgrep --heading needle a.txt b.txt
exp='a.txt:1:7:needle\na.txt:1:19:needle\na.txt:3:4:needle\n'
check vimgrep_only_matching 0 --vimgrep -o needle a.txt
check only_matching_then_vimgrep 0 -o --vimgrep needle a.txt
exp='a.txt:2:plain\n'
check vimgrep_invert_no_column 0 --vimgrep -v needle a.txt
exp='a.txt:1:7:0:alpha needle beta needle\na.txt:1:19:0:alpha needle beta needle\na.txt:3:4:31:zz needle\n'
check vimgrep_byte_offset_line_start 0 --vimgrep -b needle a.txt
exp='1:7:alpha needle beta needle\n1:19:alpha needle beta needle\n3:4:zz needle\n'
check vimgrep_no_filename 0 --vimgrep -I needle a.txt
exp='a.txt:7:alpha needle beta needle\na.txt:19:alpha needle beta needle\na.txt:4:zz needle\n'
check vimgrep_then_no_line_number 0 --vimgrep --no-line-number needle a.txt
exp='a.txt:1:7:alpha needle beta needle\na.txt:1:19:alpha needle beta needle\na.txt:3:4:zz needle\n'
check no_line_number_then_vimgrep 0 --no-line-number --vimgrep needle a.txt
check vimgrep_column_redundant 0 --vimgrep --column needle a.txt
exp='a.txt:1:7:alpha needle beta needle\na.txt:1:19:alpha needle beta needle\n'
check vimgrep_max_count_one_line 0 --vimgrep -m1 needle a.txt
exp='uni.txt:1:6:\303\251\303\251 needle x\n'
check vimgrep_unicode_byte_column 0 --vimgrep needle uni.txt
exp='tab.txt:1:2:\tneedle\n'
check vimgrep_tab_column 0 --vimgrep needle tab.txt
exp='a.txt:1:7:alpha FOUND beta FOUND\na.txt:1:19:alpha FOUND beta FOUND\na.txt:3:4:zz FOUND\n'
check vimgrep_replace_rows 0 --vimgrep -r FOUND needle a.txt
exp='a.txt:2\n'
check vimgrep_count_unaffected 0 --vimgrep -c needle a.txt
exp=''
check vimgrep_no_match 1 --vimgrep zzzqqq a.txt
exp="${PA}:${L}1${R}:7:${A1}\n${PA}:${L}1${R}:19:${A1}\n${PA}:${L}3${R}:4:${A3}\n"
check vimgrep_colour_all_matches 0 --color=always --vimgrep needle a.txt

# --- invalid values: exit 2, no stdout ------------------------------
check_err err_color_bogus --color=bogus needle a.txt
check_err err_color_uppercase --color=ALWAYS needle a.txt
check_err err_color_empty --color= needle a.txt
check_err err_color_missing_value --color
check_err err_colors_bad_colour --color=always --colors match:fg:bogus needle a.txt
check_err err_colors_bad_target --color=always --colors bogus:fg:red needle a.txt
check_err err_colors_empty --color=always --colors= needle a.txt
check_err err_colors_missing_value --colors
check_err err_heading_value --heading=1 needle a.txt
check_err err_no_heading_value --no-heading=1 needle a.txt
check_err err_vimgrep_value --vimgrep=1 needle a.txt

echo "verify_color: PASS $pass FAIL $fail"
[ "$fail" -eq 0 ]
