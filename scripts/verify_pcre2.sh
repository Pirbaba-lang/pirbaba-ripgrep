#!/bin/sh
# verify_pcre2.sh -- Step 6 PCRE2 (-P/--pcre2) verification.
#
# Pins the features only PCRE2 adds over the default engine:
# positive/negative lookahead, positive/negative lookbehind
# (incl. fixed-width alternation branches), and backreferences
# (numbered, named \k<name>, caseless, repeated-group), as whole
# lines, -o spans, -c counts and -n line numbers. Expected
# stdout is hardcoded per case (cross-checked against grep -P /
# upstream rg semantics); no oracle is needed at run time.
#
# Absent-library contract: a probe (-P 'foo(?=\d)') runs first.
# If it exits 2 with empty stdout and a stderr naming PCRE2 /
# libpcre2 as unavailable AND no system libpcre2-8 is found
# (ldconfig cache or the usual library dirs), that is the honest
# no-library behaviour, not a failure: every case is reported
# SKIP and the script exits 0. If libpcre2-8 IS present, the
# same exit 2 means the binary failed to use it, so all cases
# run and fail on their own merits. A probe that succeeds runs
# all cases even if no system library was found (bundled/static
# PCRE2). PCRE2_LIB_PRESENT=0|1 overrides library detection
# (for exercising the SKIP path where the library exists).
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_pcre2.sh
#   sh scripts/verify_pcre2.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# Output contract: file matches print "path:text"
# ("path:lineno:text" with -n, "path:count" with -c,
# "path:match" with -o); exit 0 match / 1 no match, stderr
# empty on both; an invalid PCRE2 pattern exits 2 with empty
# stdout and a non-empty stderr. RIPGREP_CONFIG_PATH is unset
# so a caller's config cannot change what is measured.
#
# Exit status: 0 = all cases passed or all skipped (no
# libpcre2), 1 = any case failed or binary missing/not
# executable, 2 = usage error. Last line is always:
#   VERIFY PCRE2 <passed>/<total> SKIP <skipped>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_pcre2.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_pcre2: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_pcre2.sh [PRG]" >&2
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
            echo "FAIL verify_pcre2: PRG binary not executable: $PRG" >&2
            echo "VERIFY PCRE2 0/1 SKIP 0"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_pcre2: PRG binary not found: $PRG" >&2
            echo "VERIFY PCRE2 0/1 SKIP 0"
            exit 1
        fi
        ;;
esac

# --- system libpcre2-8 detection --------------------------------------
case "${PCRE2_LIB_PRESENT:-}" in
    0|1) lib_present=$PCRE2_LIB_PRESENT ;;
    '')
        lib_present=0
        if command -v ldconfig >/dev/null 2>&1 \
            && ldconfig -p 2>/dev/null | grep -q 'libpcre2-8\.so'; then
            lib_present=1
        else
            for _d in /usr/lib /usr/lib64 /lib /lib64 /usr/local/lib \
                      /usr/lib/x86_64-linux-gnu /lib/x86_64-linux-gnu \
                      /usr/lib/aarch64-linux-gnu /lib/aarch64-linux-gnu; do
                # Unmatched globs stay literal and fail the -e test.
                for _f in "$_d"/libpcre2-8.so*; do
                    if [ -e "$_f" ]; then
                        lib_present=1
                        break 2
                    fi
                done
            done
        fi
        ;;
    *)
        echo "verify_pcre2: PCRE2_LIB_PRESENT must be 0 or 1" >&2
        exit 2
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-pcre2.XXXXXX") || {
    echo "FAIL verify_pcre2: cannot create temp dir" >&2
    echo "VERIFY PCRE2 0/1 SKIP 0"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_pcre2: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY PCRE2 0/1 SKIP 0"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cat >"$tmp/p.txt" <<'EOF'
foo123
foo456
foobar
bar123
aaaa
abab
ababab
xyxy
abcabc
abcab
hello world
hello there
big world
USD 42
EUR 42
42 USD
$99
EUR99
the the
the cat
tok-tok
tok-tak
Hello hello
catcat
dogcat
EOF
if [ ! -s "$tmp/p.txt" ]; then
    echo "FAIL verify_pcre2: corpus fixture missing/empty" >&2
    echo "VERIFY PCRE2 0/1 SKIP 0"
    exit 1
fi
cd "$tmp" || {
    echo "FAIL verify_pcre2: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY PCRE2 0/1 SKIP 0"
    exit 1
}

pass=0
fail=0
skip=0

# Every case name, in run order; the SKIP path walks this list
# so its count can never drift from the cases below.
case_names='lookahead_pos lookahead_neg lookahead_only_match
lookahead_stacked lookahead_no_match lookbehind_pos lookbehind_neg
lookbehind_alternation lookbehind_only_match lookbehind_no_match
backref_word backref_repeat backref_only_match backref_named
backref_caseless backref_no_match count_lookahead
line_number_lookbehind long_form_pcre2 plain_pcre2 invalid_pattern'

# --- probe: honest exit 2 with no library means SKIP all --------------
"$PRG" -P 'foo(?=\d)' p.txt >"$tmp/out" 2>"$tmp/err" </dev/null
probe_code=$?
if [ "$probe_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ "$lib_present" -eq 0 ] \
    && grep -qiE 'pcre2|libpcre' "$tmp/err" \
    && grep -qiE 'unavailable|not available|not linked|missing|no such|cannot (load|open)|failed to load' "$tmp/err"; then
    echo "SKIP verify_pcre2: libpcre2-8 absent; -P lookahead exited 2 as expected:"
    sed 's/^/  /' "$tmp/err"
    for _name in $case_names; do
        echo "SKIP verify_pcre2/$_name"
        skip=$((skip + 1))
    done
    echo "VERIFY PCRE2 0/$skip SKIP $skip"
    exit 0
fi

# check <name> <want-exit> <expected-stdout> <args...>
# Expected stdout uses \n escapes; compared byte-exact, and
# stderr must be empty (a warning is a divergence).
check() {
    _name=$1
    _want=$2
    _exp=$3
    shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_pcre2/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_pcre2/$_name: exit $_code, expected $_want"
        echo "--- expected stdout ---"
        cat "$tmp/exp"
        echo "--- actual stdout ---"
        cat "$tmp/out"
        echo "--- actual stderr ---"
        cat "$tmp/err"
        echo "--- end ---"
        fail=$((fail + 1))
    fi
}

# check_err <name> <args...>: exit 2, stdout empty, stderr
# non-empty and not an "unavailable" refusal (that would mean
# the pattern was never compiled, so nothing was verified).
check_err() {
    _name=$1
    shift
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ] \
        && ! grep -qiE 'unavailable|not available|not linked' "$tmp/err"; then
        echo "PASS verify_pcre2/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_pcre2/$_name: exit $_code, expected 2 with empty stdout and non-empty stderr"
        echo "--- actual stdout ---"
        cat "$tmp/out"
        echo "--- actual stderr ---"
        cat "$tmp/err"
        echo "--- end ---"
        fail=$((fail + 1))
    fi
}

# --- Lookahead ---------------------------------------------------------
check lookahead_pos 0 \
    'p.txt:foo123\np.txt:foo456\n' -P 'foo(?=\d)' p.txt
check lookahead_neg 0 \
    'p.txt:foobar\n' -P 'foo(?!\d)' p.txt
# -o span excludes the lookahead text itself.
check lookahead_only_match 0 \
    'p.txt:42\n' -P -o '\d+(?= USD)' p.txt
# Stacked lookaheads: lowercase + digit, whole line.
check lookahead_stacked 0 \
    'p.txt:foo123\np.txt:foo456\np.txt:bar123\n' \
    -P '^(?=.*\d)(?=.*[a-z])[a-z0-9]+$' p.txt
check lookahead_no_match 1 '' -P 'foo(?=999)' p.txt

# --- Lookbehind --------------------------------------------------------
check lookbehind_pos 0 \
    'p.txt:hello world\n' -P '(?<=hello )world' p.txt
check lookbehind_neg 0 \
    'p.txt:big world\n' -P '(?<!hello )world' p.txt
# Alternation branches of equal fixed width inside a lookbehind.
check lookbehind_alternation 0 \
    'p.txt:USD 42\np.txt:EUR 42\n' -P '(?<=(?:USD|EUR) )\d+' p.txt
# -o span excludes the lookbehind text itself.
check lookbehind_only_match 0 \
    'p.txt:99\n' -P -o '(?<=\$)\d+' p.txt
check lookbehind_no_match 1 '' -P '(?<=\$)EUR' p.txt

# --- Backreferences ----------------------------------------------------
check backref_word 0 \
    'p.txt:the the\n' -P '\b(\w+) \1\b' p.txt
check backref_repeat 0 \
    'p.txt:aaaa\np.txt:abab\np.txt:ababab\np.txt:xyxy\n' \
    -P '^(\w\w)\1+$' p.txt
check backref_only_match 0 \
    'p.txt:tok-tok\n' -P -o '(\w+)-\1' p.txt
check backref_named 0 \
    'p.txt:the the\n' -P '(?<word>\w+) \k<word>' p.txt
# Caseless backreference matches across case; numbered one above
# (backref_word) must not match "Hello hello".
check backref_caseless 0 \
    'p.txt:the the\np.txt:Hello hello\n' -P '(?i)\b([a-z]+) \1\b' p.txt
check backref_no_match 1 '' -P '^(\w+) \1x$' p.txt

# --- Counts, line numbers, flag forms ----------------------------------
check count_lookahead 0 'p.txt:2\n' -P -c 'foo(?=\d)' p.txt
check line_number_lookbehind 0 \
    'p.txt:11:hello world\n' -P -n '(?<=hello )world' p.txt
check long_form_pcre2 0 \
    'p.txt:foo123\np.txt:foo456\n' --pcre2 'foo(?=\d)' p.txt
# A pattern needing no PCRE2 feature still runs under -P.
check plain_pcre2 0 \
    'p.txt:hello world\np.txt:hello there\np.txt:Hello hello\n' \
    -P 'hello' p.txt
# Unclosed lookahead is a pattern error, never a silent no-match.
check_err invalid_pattern -P '(?=foo' p.txt

total=$((pass + fail + skip))
echo "VERIFY PCRE2 $pass/$total SKIP $skip"
[ "$fail" -eq 0 ] || exit 1
exit 0
