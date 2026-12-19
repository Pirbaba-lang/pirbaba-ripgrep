#!/bin/sh
# Case 54: invalid UTF-8 bytes around a needle in an explicit file.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# Searching is byte-oriented: invalid UTF-8 sequences (lone continuation
# bytes, 0xFF/0xFE, truncated multi-byte sequences) must neither abort
# the search with an error nor hide an ASCII needle on the same line,
# and matched lines must be printed byte-for-byte intact.
# No NUL bytes are used, so this tests invalid UTF-8 handling rather
# than binary-file detection; the file is named explicitly regardless.
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c, path only with -l.
# Exit codes: 0 = match, 1 = no match, 2 = error.

CASE="54_invalid_utf8"
PRG=${PRG:-./pirbaba-ripgrep}
fail=0

tmp=$(mktemp -d) || { echo "FAIL $CASE: cannot create temp dir"; exit 1; }
trap 'rm -rf "$tmp"' EXIT INT TERM

# check <description> <expected-exit> <args...>
# Expected stdout must already be in $tmp/want; compared byte for byte.
check() {
    desc=$1
    want_code=$2
    shift 2
    "$PRG" "$@" >"$tmp/got" 2>"$tmp/err" </dev/null
    code=$?
    if [ "$code" -ne "$want_code" ] || ! cmp -s "$tmp/want" "$tmp/got"; then
        fail=1
        echo "FAIL $CASE: $desc"
        echo "  want exit $want_code, got exit $code"
        echo "  --- expected stdout (od -c) ---"
        od -c "$tmp/want"
        echo "  --- actual stdout (od -c) ---"
        od -c "$tmp/got"
        echo "  --- actual stderr ---"
        cat "$tmp/err"
        echo "  --- end ---"
    fi
}

# Fixture (octal escapes via printf; no NUL bytes):
#   line 1: plain filler
#   line 2: <FF><FE> needle <80><81>   (never-valid bytes + lone
#                                        continuation bytes)
#   line 3: <C3>( needle <FF>          (truncated 2-byte sequence:
#                                        0xC3 followed by ASCII '(')
#   line 4: <FF><FE><80>               (invalid bytes, no needle)
{
    printf 'plain filler\n'
    printf '\377\376 needle \200\201\n'
    printf '\303( needle \377\n'
    printf '\377\376\200\n'
} >"$tmp/data.txt"

# 1. Plain search: both needle lines found despite the invalid bytes
#    around the needle, printed byte-for-byte, exit 0.
{
    printf '%s:' "$tmp/data.txt"
    printf '\377\376 needle \200\201\n'
    printf '%s:' "$tmp/data.txt"
    printf '\303( needle \377\n'
} >"$tmp/want"
check "invalid utf8 around needle" 0 needle "$tmp/data.txt"

# 2. Same with -n: path:line:text, lines 2 and 3, bytes intact.
{
    printf '%s:2:' "$tmp/data.txt"
    printf '\377\376 needle \200\201\n'
    printf '%s:3:' "$tmp/data.txt"
    printf '\303( needle \377\n'
} >"$tmp/want"
check "invalid utf8 around needle -n" 0 -n needle "$tmp/data.txt"

# 3. Count mode: exactly the two needle lines, exit 0.
printf '%s:2\n' "$tmp/data.txt" >"$tmp/want"
check "invalid utf8 needle -c" 0 -c needle "$tmp/data.txt"

# 4. Files-with-matches mode: path only, exit 0.
printf '%s\n' "$tmp/data.txt" >"$tmp/want"
check "invalid utf8 needle -l" 0 -l needle "$tmp/data.txt"

# 5. Absent needle: invalid bytes alone are not an error; empty
#    stdout, exit 1 (not 2).
: >"$tmp/want"
check "invalid utf8 no match" 1 zzz_no_such_literal_zzz "$tmp/data.txt"

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
fi
echo "FAIL $CASE"
exit 1
