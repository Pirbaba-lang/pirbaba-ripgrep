#!/bin/sh
# verify_flags_step8.sh -- Step 8 flag parity depth verification.
#
# Pins the flags wired in Step 8 slice 3 (docs/flag-step8.md):
# --null-data, --unicode/--no-unicode + --pcre2-unicode pair,
# ignore sub-toggles (--ignore-exclude, --ignore-files,
# --ignore-messages, --ignore-file-case-insensitive, each with its
# --no-* form), rg16 --in/--in0/--max-bytes, --hostname-bin, plus
# --no-include-zero/--no-stats. Separators were wired in Step 7
# and are pinned by verify_flags_step7.sh / verify_context.sh.
# Also pins the named refusals: --debug, --trace,
# --dfa-size-limit, --regex-size-limit exit 2, name the flag on
# stderr, and run no search. Fake accept is a failure here.
#
# Usage: PRG=./pirbaba-ripgrep sh scripts/verify_flags_step8.sh [PRG]
# PRG defaults to ./pirbaba-ripgrep (caller's cwd); a bare name
# uses PATH. RIPGREP_CONFIG_PATH is unset and HOME/XDG point into
# the temp corpus so a caller's config/global ignore cannot
# change what is measured. Exit 0 iff all cases pass; last line:
# FLAGS STEP8 OK <passed>/<total> on full pass,
# FLAGS STEP8 FAIL <passed>/<total> otherwise.

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help) echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_flags_step8.sh [PRG]"; exit 0 ;;
esac
[ "$#" -gt 1 ] && { echo "verify_flags_step8: too many arguments" >&2; echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_flags_step8.sh [PRG]" >&2; exit 2; }
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;
    */*) PRG="$(pwd)/$PRG" ;;
    *) ;;
esac
case "$PRG" in
    */*) [ -f "$PRG" ] && [ -x "$PRG" ] || { echo "FAIL verify_flags_step8: PRG not executable: $PRG" >&2; echo "FLAGS STEP8 FAIL 0/1"; exit 1; } ;;
    *) command -v "$PRG" >/dev/null 2>&1 || { echo "FAIL verify_flags_step8: PRG not found: $PRG" >&2; echo "FLAGS STEP8 FAIL 0/1"; exit 1; } ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-flags8.XXXXXX") || { echo "FLAGS STEP8 FAIL 0/1"; exit 1; }
tmp=$(CDPATH= cd -- "$tmp" && pwd) || { echo "FLAGS STEP8 FAIL 0/1"; exit 1; }
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$tmp/sub" "$tmp/.git/info" "$tmp/home/.config" || { echo "FLAGS STEP8 FAIL 0/1"; exit 1; }
export HOME="$tmp/home"
export XDG_CONFIG_HOME="$tmp/home/.config"
printf 'hello needle\nsecond needle here\nplain line\n' >"$tmp/a.txt"
printf 'needle in sub\n' >"$tmp/sub/b.txt"
printf 'needle with space\n' >"$tmp/sp ace.txt"
# NUL-delimited records; record 2 has an embedded LF.
printf 'alpha needle\000beta\nneedle gamma\000plain\000' >"$tmp/nul.dat"
printf 'ΑΛΦΑ\nαλφα\n' >"$tmp/greek.txt"
printf 'needle excluded\n' >"$tmp/excluded.txt"
printf 'excluded.txt\n' >"$tmp/.git/info/exclude"
printf 'needle customignored\n' >"$tmp/custom.txt"
printf 'custom.txt\n' >"$tmp/custom.ignore"
printf 'needle caseignored\n' >"$tmp/casefile.txt"
printf 'CASEFILE.txt\n' >"$tmp/.gitignore"
printf 'a.txt\nsub/b.txt\n' >"$tmp/list.txt"
printf 'sub\n' >"$tmp/list-dir.txt"
printf 'a.txt\r\nsub/b.txt\r\n' >"$tmp/list-crlf.txt"
printf 'sp ace.txt\000a.txt\000' >"$tmp/list0.bin"
printf 'a.txt\000b.txt\n' >"$tmp/list-bad.txt"
printf '#!/bin/sh\necho testhost42\n' >"$tmp/hostbin.sh"
chmod +x "$tmp/hostbin.sh"
cd "$tmp" || { echo "FLAGS STEP8 FAIL 0/1"; exit 1; }

pass=0
fail=0
_code=0

report() { # report <name> <ok:0/1>
    if [ "$2" -eq 0 ]; then
        echo "PASS verify_flags_step8/$1"
        pass=$((pass + 1))
    else
        echo "FAIL verify_flags_step8/$1 (exit=$_code)"
        echo "--- stdout ---"; cat "$tmp/out" 2>/dev/null
        echo "--- stderr ---"; cat "$tmp/err" 2>/dev/null
        echo "--- end ---"
        fail=$((fail + 1))
    fi
}

# check <name> <want-exit> <expected-stdout-%b> <args...>
# Byte-exact stdout (NULs via \000), stderr empty.
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        report "$_name" 0
    else
        report "$_name" 1
    fi
}

# check_stdin <name> <want-exit> <stdin-%b> <expected-stdout-%b> <args...>
check_stdin() {
    _name=$1; _want=$2; _in=$3; _exp=$4; shift 4
    printf '%b' "$_in" >"$tmp/in"
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" <"$tmp/in"
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        report "$_name" 0
    else
        report "$_name" 1
    fi
}

# check_has / check_lacks <name> <want-exit> <substring> <args...>
check_has() {
    _name=$1; _want=$2; _sub=$3; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && grep -qaF -- "$_sub" "$tmp/out"; then
        report "$_name" 0
    else
        report "$_name" 1
    fi
}
check_lacks() {
    _name=$1; _want=$2; _sub=$3; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && ! grep -qaF -- "$_sub" "$tmp/out"; then
        report "$_name" 0
    else
        report "$_name" 1
    fi
}

# check_refusal <name> <flag-substring> <args...>
# Exit 2, stderr names the flag, stdout empty (no search ran).
check_refusal() {
    _name=$1; _sub=$2; shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && grep -qaF -- "$_sub" "$tmp/err"; then
        report "$_name" 0
    else
        report "$_name" 1
    fi
}

# check_partial <name> <stderr-substring> <expected-stdout-%b> <args...>
# Exit 2, stderr names substring, stdout byte-exact (search still ran).
check_partial() {
    _name=$1; _sub=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 2 ] && grep -qaF -- "$_sub" "$tmp/err" && cmp -s "$tmp/exp" "$tmp/out"; then
        report "$_name" 0
    else
        report "$_name" 1
    fi
}

# --- --null-data -------------------------------------------------------
# Records split on NUL; printed record ends with NUL, embedded LF kept.
check null_data_basic 0 \
    'nul.dat:alpha needle\000nul.dat:beta\nneedle gamma\000' \
    --null-data needle nul.dat
check null_data_lineno 0 \
    'nul.dat:1:alpha needle\000nul.dat:2:beta\nneedle gamma\000' \
    --null-data -n needle nul.dat
check null_data_only 0 \
    'nul.dat:needle\000nul.dat:needle\000' \
    --null-data -o needle nul.dat
check null_data_count 0 'nul.dat:2\n' --null-data -c needle nul.dat
check null_data_no_match 1 '' --null-data zzz nul.dat
# --crlf after --null-data turns it off (rg); reverse order keeps NUL.
check null_data_then_crlf 0 \
    'nul.dat:alpha needle\000beta\nnul.dat:needle gamma\000plain\000\n' \
    --null-data --crlf needle nul.dat
check crlf_then_null_data 0 \
    'nul.dat:alpha needle\000nul.dat:beta\nneedle gamma\000' \
    --crlf --null-data needle nul.dat
# --no-crlf does not clear null-data.
check null_data_no_crlf 0 \
    'nul.dat:alpha needle\000nul.dat:beta\nneedle gamma\000' \
    --null-data --no-crlf needle nul.dat
# Implies --text: a walked NUL file is searched, not skipped as binary.
check_has null_data_implies_text 0 'alpha needle' --null-data needle .
# No negation exists in rg.
check_refusal null_data_no_negation '--no-null-data' --no-null-data needle a.txt

# --- --unicode / --no-unicode / --pcre2-unicode ------------------------
check unicode_fold_default 0 \
    'greek.txt:ΑΛΦΑ\ngreek.txt:αλφα\n' -i -F 'αλφα' greek.txt
check no_unicode_no_fold 0 \
    'greek.txt:αλφα\n' --no-unicode -i -F 'αλφα' greek.txt
check unicode_restores_fold 0 \
    'greek.txt:ΑΛΦΑ\ngreek.txt:αλφα\n' \
    --no-unicode --unicode -i -F 'αλφα' greek.txt
check no_pcre2_unicode_no_fold 0 \
    'greek.txt:αλφα\n' --no-pcre2-unicode -i -F 'αλφα' greek.txt
check pcre2_unicode_restores 0 \
    'greek.txt:ΑΛΦΑ\ngreek.txt:αλφα\n' \
    --no-unicode --pcre2-unicode -i -F 'αλφα' greek.txt
# Regex path: byte mode still matches the exact bytes, no fold.
check no_unicode_regex_exact 0 \
    'greek.txt:αλφα\n' --no-unicode -i 'αλφα' greek.txt
check no_unicode_ascii_fold 0 \
    'a.txt:hello needle\na.txt:second needle here\n' \
    --no-unicode -i 'NEEDLE' a.txt

# --- ignore sub-toggles ------------------------------------------------
# .git/info/exclude applies by default, --no-ignore-exclude lifts it,
# --ignore-exclude restores it; --no-ignore-vcs also disables exclude.
check_lacks exclude_default 0 'needle excluded' needle .
check_has exclude_no_ignore_exclude 0 'needle excluded' \
    --no-ignore-exclude needle .
check_lacks exclude_restored 0 'needle excluded' \
    --no-ignore-exclude --ignore-exclude needle .
check_has exclude_no_ignore_vcs 0 'needle excluded' \
    --no-ignore-vcs needle .
# --ignore-file applies even under --no-ignore (rg); --no-ignore-files
# disables it wherever it appears; --ignore-files restores.
check_lacks ignore_file_default 0 'needle customignored' \
    --ignore-file custom.ignore needle .
check_has ignore_file_no_ignore_files 0 'needle customignored' \
    --ignore-file custom.ignore --no-ignore-files needle .
check_has ignore_file_no_ignore_files_first 0 'needle customignored' \
    --no-ignore-files --ignore-file custom.ignore needle .
check_lacks ignore_file_restored 0 'needle customignored' \
    --no-ignore-files --ignore-files --ignore-file custom.ignore needle .
check_lacks ignore_file_under_no_ignore 0 'needle customignored' \
    --no-ignore --ignore-file custom.ignore needle .
# Missing --ignore-file: message + exit 2; --no-ignore-messages silences
# both; --ignore-messages restores the message.
check_partial ignore_messages_missing 'missing.ignore' 'a.txt:hello needle\na.txt:second needle here\n' \
    --ignore-file missing.ignore needle a.txt
check ignore_messages_silenced 0 \
    'a.txt:hello needle\na.txt:second needle here\n' \
    --no-ignore-messages --ignore-file missing.ignore needle a.txt
check_partial ignore_messages_restored 'missing.ignore' 'a.txt:hello needle\na.txt:second needle here\n' \
    --no-ignore-messages --ignore-messages \
    --ignore-file missing.ignore needle a.txt
# --ignore-file-case-insensitive: CASEFILE.txt rule vs casefile.txt.
check_has ignore_case_default 0 'needle caseignored' needle .
check_lacks ignore_case_insensitive 0 'needle caseignored' \
    --ignore-file-case-insensitive needle .
check_has ignore_case_restored 0 'needle caseignored' \
    --ignore-file-case-insensitive --no-ignore-file-case-insensitive \
    needle .

# --- --in / --in0 ------------------------------------------------------
check in_basic 0 \
    'a.txt:hello needle\na.txt:second needle here\nsub/b.txt:needle in sub\n' \
    --in list.txt needle
check in_crlf_list 0 \
    'a.txt:hello needle\na.txt:second needle here\nsub/b.txt:needle in sub\n' \
    --in list-crlf.txt needle
check in_equals_form 0 \
    'a.txt:hello needle\na.txt:second needle here\nsub/b.txt:needle in sub\n' \
    --in=list.txt needle
check in0_space_name 0 \
    'sp ace.txt:needle with space\na.txt:hello needle\na.txt:second needle here\n' \
    --in0 list0.bin needle
check in_dir_entry 0 \
    'sub/b.txt:needle in sub\n' --in list-dir.txt 'needle in sub'
check_stdin in_stdin_list 0 'a.txt\n' \
    'a.txt:hello needle\na.txt:second needle here\n' --in - needle
check_refusal in_missing_file 'nope.txt' --in nope.txt needle
check_refusal in_nul_byte '--in0' --in list-bad.txt needle
check in_files_mode 0 'a.txt\nsub/b.txt\n' --files --in list.txt

# --- --max-bytes -------------------------------------------------------
# a.txt: "hello needle\n" is 13 bytes; second match ends at 32.
check max_bytes_cut_second 0 'a.txt:hello needle\n' \
    --max-bytes 13 needle a.txt
check max_bytes_both 0 \
    'a.txt:hello needle\na.txt:second needle here\n' \
    --max-bytes 100 needle a.txt
check max_bytes_zero 1 '' --max-bytes 0 needle a.txt
check max_bytes_last_wins 0 \
    'a.txt:hello needle\na.txt:second needle here\n' \
    --max-bytes 5 --max-bytes=100 needle a.txt
# Per file: each file gets its own budget.
check max_bytes_per_file 0 \
    'a.txt:hello needle\nsub/b.txt:needle in sub\n' \
    --max-bytes 14 needle a.txt sub/b.txt
check_stdin max_bytes_stdin 0 'hello needle\nsecond needle\n' 'hello needle\n' \
    --max-bytes 13 needle
check_refusal max_bytes_bad_value 'usage' --max-bytes xyz needle a.txt

# --- --hostname-bin ----------------------------------------------------
check_has hostname_bin_host 0 'file://testhost42a.txt' \
    --hostname-bin ./hostbin.sh \
    --hyperlink-format 'file://{host}{path}' needle a.txt
check_lacks hostname_bin_cleared 0 'testhost42' \
    --hostname-bin ./hostbin.sh --hostname-bin '' \
    --hyperlink-format 'file://{host}{path}' needle a.txt

# --- --no-include-zero / --no-stats ------------------------------------
check no_include_zero 1 '' -c --include-zero --no-include-zero zzz a.txt
check_lacks no_stats 0 'matches' --stats --no-stats needle a.txt

# --- named refusals ----------------------------------------------------
check_refusal refuse_debug '--debug' --debug needle a.txt
check_refusal refuse_trace '--trace' --trace needle a.txt
check_refusal refuse_dfa '--dfa-size-limit' --dfa-size-limit 100 needle a.txt
check_refusal refuse_dfa_eq '--dfa-size-limit' --dfa-size-limit=100 needle a.txt
check_refusal refuse_regex_size '--regex-size-limit' \
    --regex-size-limit 100 needle a.txt
check_refusal refuse_regex_size_eq '--regex-size-limit' \
    --regex-size-limit=100 needle a.txt

total=$((pass + fail))
if [ "$fail" -eq 0 ]; then
    echo "FLAGS STEP8 OK $pass/$total"
    exit 0
else
    echo "FLAGS STEP8 FAIL $pass/$total"
    exit 1
fi
