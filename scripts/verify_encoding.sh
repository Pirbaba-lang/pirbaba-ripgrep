#!/bin/sh
# verify_encoding.sh -- Step 6 UTF-16 / BOM verification.
#
# Pins the --encoding subset (docs/step4/PARITY_DELTA.md #9):
# auto (default) sniffs a BOM at offset 0 only -- UTF-8 BOM
# stripped, UTF-16LE/BE BOM transcoded to UTF-8 output;
# explicit utf-16le/utf-16be transcode with or without a BOM;
# a BOM wins over a conflicting explicit label (encoding_rs
# behaviour, probed on rg 14.1.0); none disables sniffing and
# transcoding (BOM kept as raw bytes); --no-encoding reverts
# to auto; last flag wins. Lone surrogates and a truncated
# final unit become U+FFFD. No-BOM UTF-16 is NOT guessed.
# Expected stdout is hardcoded per case (cross-checked
# against upstream rg); no rg is needed at run time.
# Out of scope: non-UTF-16 WHATWG labels (latin1, shift_jis).
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_encoding.sh
#   sh scripts/verify_encoding.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# Output contract: file matches print "path:text" in
# transcoded UTF-8 ("path:lineno:text" with -n, "path:count"
# with -c), stdin prints bare text; exit 0 match / 1 no
# match / 2 usage error; stderr empty except on exit 2.
# RIPGREP_CONFIG_PATH is unset so a caller's config cannot
# change what is measured.
#
# Exit status: 0 = all cases passed, 1 = any case failed or
# binary missing/not executable, 2 = usage error. Last line
# is always:  VERIFY ENCODING <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_encoding.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_encoding: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_encoding.sh [PRG]" >&2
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
            echo "FAIL verify_encoding: PRG binary not executable: $PRG" >&2
            echo "VERIFY ENCODING 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_encoding: PRG binary not found: $PRG" >&2
            echo "VERIFY ENCODING 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-encoding.XXXXXX") || {
    echo "FAIL verify_encoding: cannot create temp dir" >&2
    echo "VERIFY ENCODING 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_encoding: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY ENCODING 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Corpus, byte-exact via octal printf (no iconv/python at run
# time). le_bom line 2: "second café € 😀" (BMP 2- and 3-byte
# UTF-8 plus a surrogate pair). be_bom/le/be hold
# "hello needle\nsecond line\n" in their encoding.
printf '\377\376\150\000\145\000\154\000\154\000\157\000\040\000\156\000\145\000\145\000\144\000\154\000\145\000\012\000\163\000\145\000\143\000\157\000\156\000\144\000\040\000\143\000\141\000\146\000\351\000\040\000\254\040\040\000\075\330\000\336\012\000' >"$tmp/le_bom.txt"
printf '\376\377\000\150\000\145\000\154\000\154\000\157\000\040\000\156\000\145\000\145\000\144\000\154\000\145\000\012\000\163\000\145\000\143\000\157\000\156\000\144\000\040\000\154\000\151\000\156\000\145\000\012' >"$tmp/be_bom.txt"
printf '\150\000\145\000\154\000\154\000\157\000\040\000\156\000\145\000\145\000\144\000\154\000\145\000\012\000\163\000\145\000\143\000\157\000\156\000\144\000\040\000\154\000\151\000\156\000\145\000\012\000' >"$tmp/le.txt"
printf '\000\150\000\145\000\154\000\154\000\157\000\040\000\156\000\145\000\145\000\144\000\154\000\145\000\012\000\163\000\145\000\143\000\157\000\156\000\144\000\040\000\154\000\151\000\156\000\145\000\012' >"$tmp/be.txt"
printf '\377\376\156\000\145\000\145\000\144\000\154\000\145\000\040\000\157\000\156\000\145\000\015\000\012\000\156\000\145\000\145\000\144\000\154\000\145\000\040\000\164\000\167\000\157\000\015\000\012\000' >"$tmp/crlf_le.txt"
printf '\377\376\164\000\141\000\151\000\154\000\040\000\156\000\145\000\145\000\144\000\154\000\145\000' >"$tmp/nonl_le.txt"
# Truncated: "needle tail" in LE plus one dangling byte 'X'.
printf '\377\376\156\000\145\000\145\000\144\000\154\000\145\000\040\000\164\000\141\000\151\000\154\000\130' >"$tmp/trunc_le.txt"
# Lone high surrogate U+D800, then " needle\n".
printf '\377\376\000\330\040\000\156\000\145\000\145\000\144\000\154\000\145\000\012\000' >"$tmp/lone_le.txt"
printf '\377\376\012\000\156\000\145\000\145\000\144\000\154\000\145\000\012\000\012\000' >"$tmp/emptyline_le.txt"
printf '\357\273\277needle first\nplain needle\n' >"$tmp/u8bom.txt"
printf 'first\n\357\273\277needle\n' >"$tmp/midbom.txt"
printf '\357\273needle\n' >"$tmp/partial_bom.txt"
printf '\377\376' >"$tmp/bom_only_le.txt"
printf '\357\273\277' >"$tmp/bom_only_u8.txt"
printf 'needle plain\n' >"$tmp/plain.txt"
mkdir -p "$tmp/dir"
cp "$tmp/le_bom.txt" "$tmp/dir/le_bom.txt"
printf 'needle plain\n' >"$tmp/dir/plain.txt"
if [ ! -s "$tmp/le_bom.txt" ] || [ ! -s "$tmp/be_bom.txt" ] || \
   [ ! -s "$tmp/u8bom.txt" ]; then
    echo "FAIL verify_encoding: corpus fixture missing/empty" >&2
    echo "VERIFY ENCODING 0/1"
    exit 1
fi
cd "$tmp" || {
    echo "FAIL verify_encoding: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY ENCODING 0/1"
    exit 1
}

pass=0
fail=0

# judge <name> <want-exit> <expected-stdout> <err:empty|nonempty>
# Expected stdout uses \n and octal escapes; compared
# byte-exact. Reads $tmp/out, $tmp/err and $_code.
judge() {
    _why=""
    [ "$_code" -eq "$2" ] || _why="$_why exit=$_code,want=$2"
    printf '%b' "$3" >"$tmp/exp"
    cmp -s "$tmp/exp" "$tmp/out" || _why="$_why stdout-differs"
    if [ "$4" = empty ] && [ -s "$tmp/err" ]; then
        _why="$_why stderr-nonempty"
    fi
    if [ "$4" = nonempty ] && [ ! -s "$tmp/err" ]; then
        _why="$_why stderr-empty"
    fi
    if [ -z "$_why" ]; then
        echo "PASS verify_encoding/$1"
        pass=$((pass + 1))
    else
        echo "FAIL verify_encoding/$1:$_why"
        echo "--- expected stdout (od) ---"
        od -c "$tmp/exp" | head -n 8
        echo "--- actual stdout (od) ---"
        od -c "$tmp/out" | head -n 8
        echo "--- actual stderr ---"
        cat "$tmp/err"
        echo "--- end ---"
        fail=$((fail + 1))
    fi
}

# check <name> <want-exit> <expected-stdout> <args...>
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    judge "$_name" "$_want" "$_exp" empty
}

# check_err <name> <expected-stdout> <args...>: exit 2, stderr set.
check_err() {
    _name=$1; _exp=$2; shift 2
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    judge "$_name" 2 "$_exp" nonempty
}

# check_stdin <name> <want-exit> <expected-stdout> <input-file> <args...>
check_stdin() {
    _name=$1; _want=$2; _exp=$3; _in=$4; shift 4
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" <"$_in"
    _code=$?
    judge "$_name" "$_want" "$_exp" empty
}

CAFE='second caf\303\251 \342\202\254 \360\237\230\200'

# --- Auto BOM sniffing (default and explicit auto) --------------------
check auto_le_bom 0 'le_bom.txt:hello needle\n' needle le_bom.txt
check auto_be_bom 0 'be_bom.txt:hello needle\n' needle be_bom.txt
check auto_explicit_le 0 'le_bom.txt:hello needle\n' \
    --encoding auto needle le_bom.txt
check auto_le_anchor 0 'le_bom.txt:hello needle\n' '^hello' le_bom.txt
check auto_be_dollar 0 'be_bom.txt:second line\n' 'line$' be_bom.txt
check auto_le_bmp 0 "le_bom.txt:$CAFE\n" 'café' le_bom.txt
check auto_le_surrogate_pair 0 "le_bom.txt:$CAFE\n" '😀' le_bom.txt
check auto_le_invert 0 "le_bom.txt:$CAFE\n" -v needle le_bom.txt
check auto_le_emptyline_lineno 0 'emptyline_le.txt:2:needle\n' \
    -n needle emptyline_le.txt
check auto_le_crlf_kept 0 \
    'crlf_le.txt:needle one\r\ncrlf_le.txt:needle two\r\n' \
    needle crlf_le.txt
check auto_le_no_trailing_newline 0 'nonl_le.txt:tail needle\n' \
    needle nonl_le.txt
# Transcoded coordinates: column/byte-offset count UTF-8 output,
# not the UTF-16 source bytes.
check auto_le_column 0 'le_bom.txt:1:7:hello needle\n' \
    --column needle le_bom.txt
check auto_le_byte_offset 0 'le_bom.txt:0:hello needle\n' \
    --byte-offset needle le_bom.txt
check auto_le_count 0 'le_bom.txt:1\n' -c needle le_bom.txt
check auto_le_only_matching 0 'le_bom.txt:needle\n' -o needle le_bom.txt
check auto_le_files_with 0 'le_bom.txt\nbe_bom.txt\n' \
    -l needle le_bom.txt be_bom.txt
check auto_le_ignore_case 0 'le_bom.txt:hello needle\n' \
    -i NEEDLE le_bom.txt
# Recursion: a BOM'd UTF-16 file is text, not binary-skipped.
check auto_recursive_dir 0 \
    'dir/le_bom.txt:hello needle\ndir/plain.txt:needle plain\n' \
    needle dir

# --- UTF-8 BOM ---------------------------------------------------------
check u8bom_stripped 0 'u8bom.txt:needle first\nu8bom.txt:plain needle\n' \
    needle u8bom.txt
check u8bom_anchor 0 'u8bom.txt:needle first\n' '^needle' u8bom.txt
check u8bom_explicit_utf8 0 'u8bom.txt:needle first\n' \
    --encoding utf-8 '^needle' u8bom.txt
# BOM is special only at offset 0; mid-file it is U+FEFF content.
check midbom_kept 0 'midbom.txt:\357\273\277needle\n' needle midbom.txt
# A partial BOM is not a BOM: bytes pass through untouched.
check partial_bom_kept 0 'partial_bom.txt:\357\273needle\n' \
    needle partial_bom.txt
check bom_only_le_no_match 1 '' needle bom_only_le.txt
check bom_only_u8_no_match 1 '' needle bom_only_u8.txt

# --- Explicit UTF-16, no BOM -------------------------------------------
check explicit_le_nobom 0 'le.txt:hello needle\n' \
    --encoding utf-16le needle le.txt
check explicit_be_nobom_short_e 0 'be.txt:hello needle\n' \
    -E utf-16be needle be.txt
check explicit_le_equals_form 0 'le.txt:hello needle\n' \
    --encoding=utf-16le needle le.txt
check explicit_le_attached_short 0 'le.txt:hello needle\n' \
    -Eutf-16le needle le.txt
# WHATWG label rules: utf-16 means LE; labels are case-insensitive.
check explicit_utf16_alias_is_le 0 'le.txt:hello needle\n' \
    --encoding utf-16 needle le.txt
check explicit_utf16_alias_not_be 1 '' --encoding utf-16 needle be.txt
check explicit_label_case_insensitive 0 'le.txt:hello needle\n' \
    --encoding UTF-16LE needle le.txt
# Matching BOM under the explicit label is stripped, not U+FEFF.
check explicit_le_matching_bom 0 'le_bom.txt:hello needle\n' \
    --encoding utf-16le needle le_bom.txt
check explicit_be_matching_bom 0 'be_bom.txt:hello needle\n' \
    --encoding utf-16be needle be_bom.txt
# A BOM wins over a conflicting explicit label (even utf-8).
check bom_wins_over_be_label 0 'le_bom.txt:hello needle\n' \
    --encoding utf-16be needle le_bom.txt
check bom_wins_over_le_label 0 'be_bom.txt:hello needle\n' \
    --encoding utf-16le needle be_bom.txt
check bom_wins_over_utf8_label 0 'le_bom.txt:hello needle\n' \
    --encoding utf-8 needle le_bom.txt
# Wrong explicit endian on BOM-less data must not match, and
# forcing UTF-16 on plain ASCII must not invent a match.
check explicit_be_on_le_nobom 1 '' --encoding utf-16be needle le.txt
check explicit_le_on_plain 1 '' --encoding utf-16le needle plain.txt

# --- No-BOM UTF-16 is not guessed; none / --no-encoding ----------------
check nobom_le_not_guessed 1 '' needle le.txt
check nobom_be_not_guessed 1 '' needle be.txt
check none_le_bom_raw 1 '' --encoding none needle le_bom.txt
check none_u8bom_kept 0 \
    'u8bom.txt:\357\273\277needle first\nu8bom.txt:plain needle\n' \
    --encoding none needle u8bom.txt
check none_u8bom_anchor_fails 1 '' --encoding none '^needle' u8bom.txt
check none_recursive_skips_utf16 0 'dir/plain.txt:needle plain\n' \
    --encoding none needle dir
# --no-encoding means back to auto (BOM sniffing on), not none.
check no_encoding_is_auto 0 'le_bom.txt:hello needle\n' \
    --no-encoding needle le_bom.txt
check no_encoding_after_explicit 1 '' \
    --encoding utf-16le --no-encoding needle le.txt
check explicit_after_no_encoding 0 'le.txt:hello needle\n' \
    --no-encoding --encoding utf-16le needle le.txt
check last_wins_none_then_auto 0 'le_bom.txt:hello needle\n' \
    --encoding none --encoding auto needle le_bom.txt
check last_wins_auto_then_none 1 '' \
    --encoding auto --encoding none needle le_bom.txt

# --- Malformed UTF-16: U+FFFD replacement ------------------------------
check lone_surrogate_replaced 0 \
    'lone_le.txt:\357\277\275 needle\n' needle lone_le.txt
check truncated_unit_replaced 0 \
    'trunc_le.txt:needle tail\357\277\275\n' needle trunc_le.txt

# --- Stdin follows the same rules --------------------------------------
check_stdin stdin_auto_le_bom 0 'hello needle\n' le_bom.txt needle
check_stdin stdin_explicit_le 0 'hello needle\n' le.txt \
    --encoding utf-16le needle
check_stdin stdin_u8bom_anchor 0 'needle first\n' u8bom.txt '^needle'
check_stdin stdin_none_le_bom 1 '' le_bom.txt --encoding none needle

# --- Usage errors --------------------------------------------------------
check_err bogus_label '' --encoding bogus-xyz needle plain.txt
check_err missing_value '' --encoding

total=$((pass + fail))
echo "VERIFY ENCODING $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
