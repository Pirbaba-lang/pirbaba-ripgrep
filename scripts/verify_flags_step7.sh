#!/bin/sh
# verify_flags_step7.sh -- Step 7 flag surface verification.
#
# Pins the (a) easy-wire list from docs/flag-step7.md: every
# negation/undo flag is exercised as positive-then-negation on a
# small corpus and must restore the plain behaviour (exact stdout
# where the format is pinned, contains/not-contains where it is
# not), plus --pretty/-p, the -u/--unrestricted ladder, the new
# shorts (-. -0 -N -E -d -G), --maxdepth/--glob-not, and
# --pcre2-version. Also pins exit 2 for flags rg does not have
# (--no-quiet, --no-vimgrep, --no-ignore-file) and for =value on
# switch-form negations (--no-encoding=<v>, --no-pre=<v>).
#
# --pcre2-version contract: with a system libpcre2-8 present it
# exits 0 and prints a line containing "PCRE2" (the dlopen'd
# library's own version string; no exact version is asserted).
# Without libpcre2 it exits 1 and must not print a fake version.
# The script detects the library itself (ldconfig cache or the
# usual library dirs) and branches; PCRE2_LIB_PRESENT=0|1
# overrides detection, as in verify_pcre2.sh.
#
# Usage: PRG=./pirbaba-ripgrep sh scripts/verify_flags_step7.sh [PRG]
# PRG defaults to ./pirbaba-ripgrep (caller's cwd); a bare name
# uses PATH. RIPGREP_CONFIG_PATH is unset so a caller's config
# cannot change what is measured. Exit 0 iff all cases pass;
# last line: FLAGS STEP7 OK <passed>/<total> on full pass,
# FLAGS STEP7 FAIL <passed>/<total> otherwise.

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help) echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_flags_step7.sh [PRG]"; exit 0 ;;
esac
[ "$#" -gt 1 ] && { echo "verify_flags_step7: too many arguments" >&2; echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_flags_step7.sh [PRG]" >&2; exit 2; }
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;
    */*) PRG="$(pwd)/$PRG" ;;
    *) ;;
esac
case "$PRG" in
    */*) [ -f "$PRG" ] && [ -x "$PRG" ] || { echo "FAIL verify_flags_step7: PRG not executable: $PRG" >&2; echo "FLAGS STEP7 FAIL 0/1"; exit 1; } ;;
    *) command -v "$PRG" >/dev/null 2>&1 || { echo "FAIL verify_flags_step7: PRG not found: $PRG" >&2; echo "FLAGS STEP7 FAIL 0/1"; exit 1; } ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-flags7.XXXXXX") || { echo "FLAGS STEP7 FAIL 0/1"; exit 1; }
tmp=$(CDPATH= cd -- "$tmp" && pwd) || { echo "FLAGS STEP7 FAIL 0/1"; exit 1; }
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$tmp/sub" "$tmp/.git" || { echo "FLAGS STEP7 FAIL 0/1"; exit 1; }
printf 'hello needle\nsecond needle here\nplain line\n' >"$tmp/a.txt"
printf 'needle in sub\n' >"$tmp/sub/b.txt"
printf 'needle hidden\n' >"$tmp/.hidden.txt"
printf 'needle ignored\n' >"$tmp/ignored.txt"
printf 'ignored.txt\n' >"$tmp/.gitignore"
printf 'nothing here\n' >"$tmp/nomatch.txt"
printf 'needle before\000needle after\n' >"$tmp/bin.dat"
printf 'needle crlf\r\nother\r\n' >"$tmp/crlf.txt"
printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa needle tail\n' >"$tmp/long.txt"
# UTF-16LE with BOM: "needle utf\n" -- auto must sniff the BOM.
printf '\377\376n\000e\000e\000d\000l\000e\000 \000u\000t\000f\000\n\000' >"$tmp/bom16.txt"
cd "$tmp" || { echo "FLAGS STEP7 FAIL 0/1"; exit 1; }

pass=0
fail=0

report() { # report <name> <ok:0/1>
    if [ "$2" -eq 0 ]; then
        echo "PASS verify_flags_step7/$1"
        pass=$((pass + 1))
    else
        echo "FAIL verify_flags_step7/$1 (exit=$_code)"
        fail=$((fail + 1))
    fi
}

# check <name> <want-exit> <expected-stdout-%b> <args...>
# Byte-exact stdout, stderr empty.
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

# check_has <name> <want-exit> <substring> <args...>
check_has() {
    _name=$1; _want=$2; _sub=$3; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && grep -qF -- "$_sub" "$tmp/out"; then
        report "$_name" 0
    else
        report "$_name" 1
    fi
}

# check_lacks <name> <want-exit> <substring> <args...>
check_lacks() {
    _name=$1; _want=$2; _sub=$3; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && ! grep -qF -- "$_sub" "$tmp/out"; then
        report "$_name" 0
    else
        report "$_name" 1
    fi
}

# check_exit <name> <want-exit> <args...>  (stdout not asserted)
check_exit() {
    _name=$1; _want=$2; shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ]; then
        report "$_name" 0
    else
        report "$_name" 1
    fi
}

PLAIN='a.txt:hello needle\na.txt:second needle here\n'

# --- --pcre2-version: branch on real libpcre2 presence ---
lib_present=${PCRE2_LIB_PRESENT:-}
if [ -z "$lib_present" ]; then
    lib_present=0
    if command -v ldconfig >/dev/null 2>&1 && ldconfig -p 2>/dev/null | grep -qi 'libpcre2-8'; then
        lib_present=1
    else
        for d in /usr/lib /usr/lib64 /usr/local/lib /lib \
                 /usr/lib/x86_64-linux-gnu /usr/lib/aarch64-linux-gnu; do
            for f in "$d"/libpcre2-8.so*; do
                [ -e "$f" ] && lib_present=1
            done
        done
    fi
fi
if [ "$lib_present" -eq 1 ]; then
    check_has pcre2-version 0 'PCRE2' --pcre2-version
else
    check_lacks pcre2-version-absent 1 'PCRE2 1' --pcre2-version
fi

# --- long bool negations: positive then negation = plain ---
check no-column        0 "$PLAIN" --column --no-column needle a.txt
check no-byte-offset   0 "$PLAIN" --byte-offset --no-byte-offset needle a.txt
check no-json          0 "$PLAIN" --json --no-json needle a.txt
check no-stats-wired 0 "$PLAIN" --stats --no-stats needle a.txt
check no-search-zip    0 "$PLAIN" --search-zip --no-search-zip needle a.txt
check no-invert-match  0 "$PLAIN" --invert-match --no-invert-match needle a.txt
check include-zero     1 'nomatch.txt:0\n' -c --include-zero needle nomatch.txt
check no-include-zero-wired 1 '' -c --include-zero --no-include-zero needle nomatch.txt
check_lacks no-max-columns-preview 0 'omitted' \
    -M 20 --max-columns-preview --no-max-columns-preview needle long.txt
check_exit no-multiline       1 -U --no-multiline 'hello needle
second' a.txt
check_exit no-multiline-dotall 1 --multiline-dotall --no-multiline-dotall \
    'hello needle.second' a.txt
check_has  multiline-dotall-kept 0 'hello needle' \
    --multiline-dotall --no-multiline --multiline 'hello needle.second' a.txt
check_lacks no-binary 0 'needle before' --text --no-binary needle bin.dat
check_lacks no-text   0 'needle before' --binary --no-text needle bin.dat
check_has  crlf       0 'needle crlf' --crlf 'needle crlf$' crlf.txt
# Step 12: plain $ kebol LF/EOF-er age, CR line-er ongsho bole
# --no-crlf-e 'needle crlf$' CRLF line-e match kore na (rg).
check_exit no-crlf    1 --crlf --no-crlf 'needle crlf$' crlf.txt
check_has  no-fixed-strings 0 'hello needle' -F --no-fixed-strings 'need.e' a.txt

# --- ignore family undos ---
check_lacks ignore     0 'ignored.txt' --no-ignore --ignore needle .
check_lacks ignore-vcs 0 'ignored.txt' --no-ignore-vcs --ignore-vcs needle .
check no-ignore-dot-undo    0 "$PLAIN" --no-ignore-dot --ignore-dot needle a.txt
check no-ignore-global-undo 0 "$PLAIN" --no-ignore-global --ignore-global needle a.txt
check no-ignore-parent-undo 0 "$PLAIN" --no-ignore-parent --ignore-parent needle a.txt
check messages     0 "$PLAIN" --no-messages --messages needle a.txt
check require-git  0 "$PLAIN" --no-require-git --require-git needle a.txt

# --- value-flag negations (switch form only) ---
# --no-encoding reverts to auto: BOM sniffing must come back.
check_has no-encoding 0 'needle utf' --encoding none --no-encoding needle bom16.txt
# --no-pre drops the preprocessor: pattern sees the original text.
check_has no-pre 0 'hello needle' --pre 'sed s/needle/NEEDLE/g' --no-pre needle a.txt

# --- deprecated sort-files pair ---
check sort-files 0 'a.txt:hello needle\na.txt:second needle here\nsub/b.txt:needle in sub\n' \
    --sortr=path --sort-files needle a.txt sub/b.txt
check_has no-sort-files 0 'needle in sub' \
    --sort-files --no-sort-files needle a.txt sub/b.txt

# --- compositions: --pretty/-p, -u ladder ---
esc=$(printf '\033')
check_has pretty 0 "$esc" --pretty needle a.txt
check_has pretty-heading-lineno 0 ':hello' --pretty needle a.txt
check_has short-p 0 "$esc" -p needle a.txt
check_has unrestricted-1 0 'ignored.txt' -u needle .
check_has unrestricted-2 0 '.hidden.txt' -uu needle .
check_has unrestricted-3 0 'bin.dat' -uuu needle .
check_has unrestricted-long 0 'ignored.txt' --unrestricted needle .
check_exit unrestricted-4-errors 2 -uuuu needle .

# --- new shorts and value aliases ---
check_has short-dot-hidden 0 '.hidden.txt' -. needle .
check short-0-null 0 'a.txt\000hello needle\na.txt\000second needle here\n' \
    -0 needle a.txt
check short-N 0 "$PLAIN" -n -N needle a.txt
check_has short-E-encoding 0 'needle utf' -E utf-16le needle bom16.txt
check_lacks short-d-depth 0 'sub/b.txt' -d 1 needle .
check_lacks maxdepth-alias 0 'sub/b.txt' --maxdepth=1 needle .
check_lacks short-G-glob-not 0 'a.txt:' -g '*.txt' -G 'a.txt' needle .
check_has glob-not-long 0 'sub/b.txt' --glob-not 'a.txt' needle .

# --- flags rg does not have / bad negation forms: exit 2 ---
check_exit no-quiet-refused       2 --no-quiet needle a.txt
check_exit no-vimgrep-refused     2 --no-vimgrep needle a.txt
check_exit no-ignore-file-refused 2 --no-ignore-file needle a.txt
check_exit no-encoding-value-refused 2 --no-encoding=utf-8 needle a.txt
check_exit no-pre-value-refused      2 --no-pre=cat needle a.txt

total=$((pass + fail))
if [ "$fail" -eq 0 ]; then
    echo "FLAGS STEP7 OK $pass/$total"
    exit 0
else
    echo "FLAGS STEP7 FAIL $pass/$total"
    exit 1
fi
