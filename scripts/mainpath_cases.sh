#!/bin/sh
# mainpath_cases.sh -- Step 6 main-path cases for pirbaba-ripgrep.
#
# Covers the behaviours that only show up on the real main path
# (argv/env/tty/filesystem), as opposed to module selftests:
#   * NO_COLOR env (set, and set-but-empty) with --color=auto,
#     and NO_COLOR vs an explicit --color=always;
#   * --color=auto / default colour when stdout is NOT a tty
#     (stdout is redirected to a file here, so auto must be plain);
#   * a >8 MiB file generated under ${TMPDIR:-/tmp}: matches at
#     the start and past 8 MiB, exact line number / byte offset,
#     count, -m early stop, whole-file no-match. This pins the
#     observable result of streaming/mmap/read-all alike; bounded
#     memory itself is an RSS/bench claim, not proven here;
#   * Unicode -i folding of Greek and Cyrillic literals (-F, so
#     the regex engine is not what is being measured);
#   * -P lookaround exit code: honest refusal (exit 2, empty
#     stdout, message on stderr) OR a real PCRE2 match (exit 0,
#     exact line) both PASS -- silently approximating it (exit 1,
#     or exit 0 with the wrong line) FAILs;
#   * --version and --pcre2-version.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/mainpath_cases.sh
#   sh scripts/mainpath_cases.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (relative to the caller's
# working directory; resolved before this script cd's into its
# temp corpus). A bare name is left for PATH lookup. An optional
# positional argument overrides PRG.
#
# Expected-fail policy: a behaviour that is not wired yet must
# not block the integrator, so it is reported as
#   SKIP mainpath_cases/<name>: expected-fail, not yet wired (...)
# instead of FAIL. SKIP is only for the recognisable not-yet-
# wired signatures named at each case (unknown-flag exit 2,
# colour silently plain, -i matching only the exact-case line,
# --pcre2-version refused/unanswered). Anything else that
# diverges is a FAIL. Test outcomes always exit 0 overall
# (pass, skip and fail alike) and the last line is always:
#   MAINPATH CASES pass=<p> skip=<s> fail=<f> total=<t>
# so a caller that wants a gate must grep for FAIL / fail=0.
# Only script misuse (too many arguments) exits 2.
#
# RIPGREP_CONFIG_PATH and NO_COLOR are unset up front: the binary
# reads both, so a caller's environment must not change what
# these cases measure. Cases that need NO_COLOR set it per-run
# via env(1). TERM is set per-run where it matters.

set -u

unset RIPGREP_CONFIG_PATH
unset NO_COLOR

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/mainpath_cases.sh [PRG]"
        echo "MAINPATH CASES pass=0 skip=0 fail=0 total=0"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "mainpath_cases: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/mainpath_cases.sh [PRG]" >&2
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

pass=0
skip=0
fail=0

summary() {
    echo "MAINPATH CASES pass=$pass skip=$skip fail=$fail total=$((pass + skip + fail))"
}

case "$PRG" in
    */*)
        # -f as well as -x: a directory is "executable" too.
        if [ ! -f "$PRG" ] || [ ! -x "$PRG" ]; then
            echo "SKIP mainpath_cases/binary_present: expected-fail, not yet wired (PRG not executable: $PRG)"
            skip=$((skip + 1))
            summary
            exit 0
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "SKIP mainpath_cases/binary_present: expected-fail, not yet wired (PRG not found: $PRG)"
            skip=$((skip + 1))
            summary
            exit 0
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-mainpath.XXXXXX") || {
    echo "FAIL mainpath_cases/setup: cannot create temp dir under ${TMPDIR:-/tmp}"
    fail=$((fail + 1))
    summary
    exit 0
}
# Anchor tmp at an absolute path (see wired_cases.sh): a relative
# TMPDIR would break "$tmp/exp" after the cd and the EXIT trap.
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL mainpath_cases/setup: cannot resolve temp dir: $tmp"
    fail=$((fail + 1))
    summary
    exit 0
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# --- corpus -----------------------------------------------------------
printf 'alpha needle beta\nneedle hay\nplain\n' >"$tmp/a.txt"

# Greek: line 1 upper, line 2 lower (ALPHA LAMBDA PHI ALPHA).
#   upper U+0391 U+039B U+03A6 U+0391, lower U+03B1 U+03BB U+03C6 U+03B1
printf '\316\221\316\233\316\246\316\221 needle\n\316\261\316\273\317\206\316\261 needle\nplain\n' \
    >"$tmp/greek.txt"
greek_lower=$(printf '\316\261\316\273\317\206\316\261')
greek_upper=$(printf '\316\221\316\233\316\246\316\221')

# Cyrillic: line 1 upper, line 2 lower (PRIVET).
#   upper U+041F U+0420 U+0418 U+0412 U+0415 U+0422
#   lower U+043F U+0440 U+0438 U+0432 U+0435 U+0442
printf '\320\237\320\240\320\230\320\222\320\225\320\242 needle\n\320\277\321\200\320\270\320\262\320\265\321\202 needle\nplain\n' \
    >"$tmp/cyrillic.txt"
cyr_lower=$(printf '\320\277\321\200\320\270\320\262\320\265\321\202')
cyr_upper=$(printf '\320\237\320\240\320\230\320\222\320\225\320\242')

# Large file, >8 MiB (8388608 bytes), generated in /tmp:
#   line 1:        "needle start\n"          (13 bytes)
#   lines 2..140001: 140000 filler lines, 63 chars + "\n" (64 each)
#   line 140002:   "needle end\n" at byte offset 13 + 8960000
# Total 13 + 8960000 + 11 = 8960024 bytes.
{
    printf 'needle start\n'
    awk 'BEGIN { s = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_";
                  for (i = 0; i < 140000; i++) print s }'
    printf 'needle end\n'
} >"$tmp/large.txt"

for _f in a.txt greek.txt cyrillic.txt large.txt; do
    if [ ! -s "$tmp/$_f" ]; then
        echo "FAIL mainpath_cases/setup: corpus fixture missing/empty: $_f"
        fail=$((fail + 1))
        summary
        exit 0
    fi
done
large_size=$(wc -c <"$tmp/large.txt")
# wc may pad with spaces; strip them for the numeric test/message.
large_size=$(printf '%s' "$large_size" | tr -d ' ')
case "$large_size" in
    ''|*[!0-9]*)
        echo "FAIL mainpath_cases/setup: cannot size large.txt (wc said: $large_size)"
        fail=$((fail + 1))
        summary
        exit 0
        ;;
esac
if [ "$large_size" -le 8388608 ]; then
    echo "FAIL mainpath_cases/setup: large.txt is $large_size bytes, need >8388608 (8 MiB)"
    fail=$((fail + 1))
    summary
    exit 0
fi
echo "INFO mainpath_cases/large_fixture: large.txt $large_size bytes (>8 MiB) in $tmp"

cd "$tmp" || {
    echo "FAIL mainpath_cases/setup: cannot cd to temp corpus: $tmp"
    fail=$((fail + 1))
    summary
    exit 0
}

# --- helpers ----------------------------------------------------------
# Every case records exactly one PASS, SKIP or FAIL. The run under
# test always has stdout redirected to a file (never a tty) and
# stdin from /dev/null, so colour-auto and pattern handling are
# measured on the tty-less main path.

esc=$(printf '\033')

record_pass() {
    echo "PASS mainpath_cases/$1"
    pass=$((pass + 1))
}

record_skip() {
    # record_skip <name> <reason>
    echo "SKIP mainpath_cases/$1: expected-fail, not yet wired ($2)"
    skip=$((skip + 1))
}

dump_capped() {
    head -c 2048 "$1" 2>/dev/null
    _sz=$(wc -c <"$1" 2>/dev/null || echo 0)
    _sz=$(printf '%s' "$_sz" | tr -d ' ')
    case "$_sz" in
        ''|*[!0-9]*) _sz=0 ;;
    esac
    if [ "$_sz" -gt 2048 ]; then
        echo "... [truncated: $_sz bytes total]"
    fi
}

record_fail() {
    # record_fail <name> <want-exit> <got-exit>
    # Expected stdout (or a description of it) must be in "$tmp/exp".
    echo "FAIL mainpath_cases/$1: exit $3, expected $2"
    echo "--- expected stdout ---"
    dump_capped "$tmp/exp"
    echo "--- actual stdout ---"
    dump_capped "$tmp/out"
    echo "--- actual stderr ---"
    dump_capped "$tmp/err"
    echo "--- end ---"
    fail=$((fail + 1))
}

has_esc() {
    # has_esc <file>: true if the file contains an ESC byte.
    case "$(cat "$1")" in
        *"$esc"*) return 0 ;;
        *) return 1 ;;
    esac
}

contains() {
    # contains <file> <literal>
    case "$(cat "$1")" in
        *"$2"*) return 0 ;;
        *) return 1 ;;
    esac
}

is_unknown_flag_refusal() {
    # The not-yet-wired signature for a flag/env surface: exit 2,
    # nothing searched (empty stdout), a message on stderr.
    # Uses the globals _code, "$tmp/out", "$tmp/err".
    [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]
}

# check_plain_exact <name> <want-exit> <skip-on-refusal:0|1>
# "$tmp/exp" is the byte-exact expected stdout, "$tmp/out"/"$tmp/err"
# and $_code are from the run just made. Plain means: no ESC bytes.
check_plain_exact() {
    if [ "$_code" -eq "$2" ] && [ ! -s "$tmp/err" ] \
        && cmp -s "$tmp/exp" "$tmp/out" && ! has_esc "$tmp/out"; then
        record_pass "$1"
    elif [ "$3" -eq 1 ] && is_unknown_flag_refusal; then
        record_skip "$1" "exit 2, empty stdout: flag/env surface refused"
    else
        record_fail "$1" "$2" "$_code"
    fi
}

# --- colour: tty-less auto, NO_COLOR, never/always --------------------
printf 'a.txt:alpha needle beta\na.txt:needle hay\n' >"$tmp/exp"

# Default (no --color): stdout is a file, not a tty -> plain.
env TERM=xterm "$PRG" 'needle' a.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact color_default_ttyless_plain 0 0

# Explicit auto, tty-less, TERM healthy, NO_COLOR unset -> plain.
# (Isolates tty-ness: TERM/NO_COLOR are not the suppressor here.)
env TERM=xterm "$PRG" --color=auto 'needle' a.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact color_auto_ttyless_plain 0 1

# NO_COLOR set (non-empty) + auto -> plain.
env TERM=xterm NO_COLOR=1 "$PRG" --color=auto 'needle' a.txt \
    >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact color_no_color_auto_plain 0 1

# NO_COLOR set-but-empty: presence alone disables auto upstream.
# Tty-less output cannot distinguish that from auto-off, so this
# pins "no ESC, exact plain output" only -- the empty-vs-unset
# distinction itself needs a pty and is not claimed here.
env TERM=xterm NO_COLOR= "$PRG" --color=auto 'needle' a.txt \
    >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact color_no_color_empty_auto_plain 0 1

# TERM=dumb + auto, tty-less -> plain either way; pins no crash
# and no ESC leaking through the dumb-terminal path.
env TERM=dumb "$PRG" --color=auto 'needle' a.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact color_term_dumb_auto_plain 0 1

# --color=never -> plain, byte-exact.
env TERM=xterm "$PRG" --color=never 'needle' a.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact color_never_plain 0 1

# --color=always on a pipe/file -> ESC present, match text present.
# Plain exit-0 output here means colour emission is not wired yet.
printf 'stdout containing ESC and: needle\n' >"$tmp/exp"
env TERM=xterm "$PRG" --color=always 'needle' a.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
if [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] \
    && has_esc "$tmp/out" && contains "$tmp/out" 'needle'; then
    record_pass color_always_emits_esc
elif is_unknown_flag_refusal; then
    record_skip color_always_emits_esc "--color refused with exit 2"
elif [ "$_code" -eq 0 ] && ! has_esc "$tmp/out" && contains "$tmp/out" 'needle'; then
    record_skip color_always_emits_esc "--color=always produced plain output"
else
    record_fail color_always_emits_esc 0 "$_code"
fi

# NO_COLOR must NOT override an explicit --color=always (upstream).
# Plain output here = NO_COLOR handling wired ahead of the flag,
# or colour not wired at all; either way expected-fail for now.
env TERM=xterm NO_COLOR=1 "$PRG" --color=always 'needle' a.txt \
    >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
if [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] \
    && has_esc "$tmp/out" && contains "$tmp/out" 'needle'; then
    record_pass color_no_color_does_not_override_always
elif is_unknown_flag_refusal; then
    record_skip color_no_color_does_not_override_always "--color refused with exit 2"
elif [ "$_code" -eq 0 ] && ! has_esc "$tmp/out" && contains "$tmp/out" 'needle'; then
    record_skip color_no_color_does_not_override_always \
        "NO_COLOR suppressed --color=always, or colour not wired"
else
    record_fail color_no_color_does_not_override_always 0 "$_code"
fi

# --- large file (>8 MiB): streaming-observable results ----------------
printf 'large.txt:1:needle start\nlarge.txt:140002:needle end\n' >"$tmp/exp"
"$PRG" -n 'needle' large.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact large_match_start_and_past_8mib 0 0

printf 'large.txt:8960013:needle end\n' >"$tmp/exp"
"$PRG" -b 'needle end' large.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
# -b/--byte-offset spelling is the only wobble allowed to SKIP;
# a wrong offset is a FAIL, not a skip.
check_plain_exact large_byte_offset_past_8mib 0 1

printf 'large.txt:2\n' >"$tmp/exp"
"$PRG" -c 'needle' large.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact large_count 0 0

printf 'large.txt:needle start\n' >"$tmp/exp"
"$PRG" -m 1 'needle' large.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact large_max_count_one_early 0 0

: >"$tmp/exp"
"$PRG" -q 'needle' large.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact large_quiet_match 0 0

: >"$tmp/exp"
"$PRG" 'zzz_no_such_needle' large.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact large_no_match_scans_whole_file 1 0

# --- Unicode -i: Greek / Cyrillic literals ----------------------------
# Exact-case literal first: proves UTF-8 literal search itself, so
# an -i miss below is attributable to folding, not to the bytes.
printf 'greek.txt:%s needle\n' "$greek_lower" >"$tmp/exp"
"$PRG" -F "$greek_lower" greek.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact unicode_greek_literal_exact 0 0

printf 'cyrillic.txt:%s needle\n' "$cyr_lower" >"$tmp/exp"
"$PRG" -F "$cyr_lower" cyrillic.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact unicode_cyrillic_literal_exact 0 0

# -i with a lower-case pattern must match BOTH lines. Matching
# only the exact-case line is the known ASCII+Latin-1 subset
# signature -> SKIP; matching neither, or erroring, is a FAIL.
check_icase_both() {
    # check_icase_both <name> <pattern> <file> <upper> <lower>
    printf '%s:%s needle\n%s:%s needle\n' "$3" "$4" "$3" "$5" >"$tmp/exp"
    "$PRG" -F -i "$2" "$3" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        record_pass "$1"
        return
    fi
    # Exact-case-only output (whichever case the pattern was in).
    printf '%s:%s needle\n' "$3" "$2" >"$tmp/exp.only"
    if [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp.only" "$tmp/out"; then
        record_skip "$1" "-i matched exact case only: Unicode folding not wired into main path"
        return
    fi
    record_fail "$1" 0 "$_code"
}

check_icase_both unicode_greek_icase_lower_pattern \
    "$greek_lower" greek.txt "$greek_upper" "$greek_lower"
check_icase_both unicode_greek_icase_upper_pattern \
    "$greek_upper" greek.txt "$greek_upper" "$greek_lower"
check_icase_both unicode_cyrillic_icase_lower_pattern \
    "$cyr_lower" cyrillic.txt "$cyr_upper" "$cyr_lower"
check_icase_both unicode_cyrillic_icase_upper_pattern \
    "$cyr_upper" cyrillic.txt "$cyr_upper" "$cyr_lower"

# --- -P lookaround exit code ------------------------------------------
# PASS is either honest refusal (2/empty/stderr) or a real match
# (0/exact line). Exit 1 (searched, found nothing) means the
# lookaround was silently approximated -- that FAILs.
check_pcre2_lookaround() {
    # check_pcre2_lookaround <name> <pattern> <expected-line-if-real>
    printf '%s\n' "$3" >"$tmp/exp"
    "$PRG" -P "$2" a.txt >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        record_pass "$1"
    elif [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        record_pass "$1"
    else
        printf 'exit 2 with empty stdout, or exit 0 with: %s\n' "$3" >"$tmp/exp"
        record_fail "$1" "2-or-0" "$_code"
    fi
}

check_pcre2_lookaround pcre2_lookahead_exit_code \
    'needle(?= hay)' 'a.txt:needle hay'
check_pcre2_lookaround pcre2_negative_lookahead_exit_code \
    'needle(?! hay)' 'a.txt:alpha needle beta'
check_pcre2_lookaround pcre2_lookbehind_exit_code \
    '(?<=alpha )needle' 'a.txt:alpha needle beta'

# -P itself must not refuse everything: a plain pattern still runs
# (on the subset engine today, on real PCRE2 once wired).
printf 'a.txt:alpha needle beta\na.txt:needle hay\n' >"$tmp/exp"
"$PRG" -P 'needle' a.txt >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
check_plain_exact pcre2_plain_pattern_runs 0 1

# --- --version / --pcre2-version --------------------------------------
printf 'stdout naming pirbaba-ripgrep with a version number\n' >"$tmp/exp"
"$PRG" --version >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
if [ "$_code" -eq 0 ] && [ -s "$tmp/out" ] \
    && contains "$tmp/out" 'pirbaba-ripgrep' \
    && contains "$tmp/out" '.'; then
    record_pass version_long
elif is_unknown_flag_refusal; then
    record_skip version_long "--version refused with exit 2"
else
    record_fail version_long 0 "$_code"
fi

# --pcre2-version: PASS only if it actually answers with a PCRE2
# version (name + dotted number). Refusal (exit 2) or a generic
# version banner with no PCRE2 in it is the not-yet-wired state.
printf 'stdout naming PCRE2 with a dotted version number\n' >"$tmp/exp"
"$PRG" --pcre2-version >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
if [ "$_code" -eq 0 ] && [ -s "$tmp/out" ] \
    && contains "$tmp/out" 'PCRE2' && contains "$tmp/out" '.'; then
    record_pass pcre2_version_long
elif is_unknown_flag_refusal; then
    record_skip pcre2_version_long "--pcre2-version refused with exit 2"
elif [ "$_code" -eq 0 ] && [ -s "$tmp/out" ]; then
    record_skip pcre2_version_long "--pcre2-version answered without a PCRE2 version"
else
    record_fail pcre2_version_long 0 "$_code"
fi

# --- summary ------------------------------------------------------------
summary
exit 0
