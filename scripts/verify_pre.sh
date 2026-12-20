#!/bin/sh
# verify_pre.sh -- Step 6 --pre/--pre-glob and -z/--search-zip
# verification.
#
# Pins: --pre CMD runs CMD with the file path appended and
# searches its stdout instead of the file (transform and
# path-argument proof via a helper script, so a raw-file
# search cannot pass), --pre=CMD form, last --pre wins,
# --pre-glob restricts the preprocessor to matching paths
# (others searched raw; glob alone is a no-op), -c/-n over
# preprocessed output, stdin ignoring both flags, -z
# decompressing gz/tgz/bz2/xz/zst/lz4/br (extension match
# is case-insensitive) while plain files pass through raw,
# mixed plain+compressed operands, recursion into a
# directory holding a .gz, and a .gz without -z not
# matching its plaintext. A --pre-glob mismatch falls
# through to -z decompression.
#
# Skip-safe: every case needing an external program
# (cat/false for --pre, the format's compressor for -z)
# is SKIPped, counted, and never failed when that program
# is absent from /usr/bin and /bin -- the only places
# src/main.prr run_preprocessor looks up a bare program
# name (exec as-is, then /usr/bin/, then /bin/; no PATH
# search), so a tool found only elsewhere on PATH still
# SKIPs. Fixture compression failing also SKIPs its case.
# PRE_TOOL_DIRS (colon list, default /usr/bin:/bin)
# overrides the lookup dirs, e.g. PRE_TOOL_DIRS=/nonexistent
# exercises the SKIP paths. Helper-script cases need no
# external program and always run.
#
# Error cases (missing --pre program, --pre false,
# corrupt .gz) pin only "no stdout, exit non-zero":
# upstream rg exits 2 there, this binary currently
# ignores the child status and exits 1, and either must
# pass until that gap closes. Deliberately not pinned:
# -z/--pre precedence by order (rg is last-wins; this
# binary always prefers --pre), --no-pre/--no-search-zip
# and empty --pre '' (not implemented), and space-split
# --pre 'cmd args' (this binary splits, rg does not).
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_pre.sh
#   sh scripts/verify_pre.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# Output contract: file matches print "path:text"
# ("path:lineno:text" with -n, "path:count" with -c),
# stdin prints bare text; exit 0 match / 1 no match,
# stderr empty on both. RIPGREP_CONFIG_PATH is unset so a
# caller's config cannot inject a --pre of its own.
#
# Exit status: 0 = all cases passed or skipped, 1 = any
# case failed or binary missing/not executable, 2 = usage
# error. Last line is always:
#   VERIFY PRE <passed>/<total> SKIP <skipped>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_pre.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_pre: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_pre.sh [PRG]" >&2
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
            echo "FAIL verify_pre: PRG binary not executable: $PRG" >&2
            echo "VERIFY PRE 0/1 SKIP 0"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_pre: PRG binary not found: $PRG" >&2
            echo "VERIFY PRE 0/1 SKIP 0"
            exit 1
        fi
        ;;
esac

# tool_path <name>: print $PRE_TOOL_DIRS/<name> if executable
# there (where run_preprocessor can exec a bare name), else
# fail. Used both to gate cases and to build fixtures, so
# the fixture tool is the very binary the case will exec.
tool_path() {
    _tp_dirs=${PRE_TOOL_DIRS:-/usr/bin:/bin}
    _tp_ifs=$IFS
    IFS=:
    # shellcheck disable=SC2086 # deliberate colon split
    set -- $1 $_tp_dirs
    IFS=$_tp_ifs
    _tp_name=$1
    shift
    for _tp_d in "$@"; do
        if [ -n "$_tp_d" ] && [ -x "$_tp_d/$_tp_name" ]; then
            printf '%s/%s\n' "$_tp_d" "$_tp_name"
            return 0
        fi
    done
    return 1
}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-pre.XXXXXX") || {
    echo "FAIL verify_pre: cannot create temp dir" >&2
    echo "VERIFY PRE 0/1 SKIP 0"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_pre: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY PRE 0/1 SKIP 0"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Corpus: a.txt matches twice, b.log once, plain.txt never.
# Helpers use only sh builtins (the preprocessor child gets
# an empty environment): prefix.sh rewrites every line so
# only transformed text can match 'PRE ', path.sh proves
# the file path arrives as an argument.
mkdir -p "$tmp/tree"
printf 'alpha needle\nbeta\ngamma needle\n' >"$tmp/a.txt"
printf 'delta needle\n' >"$tmp/b.log"
printf 'epsilon\n' >"$tmp/plain.txt"
printf 'not compressed needle\n' >"$tmp/bad.gz"
cat >"$tmp/prefix.sh" <<'EOF'
#!/bin/sh
while IFS= read -r _line || [ -n "$_line" ]; do
    printf 'PRE %s\n' "$_line"
done <"$1"
EOF
cat >"$tmp/path.sh" <<'EOF'
#!/bin/sh
printf 'needle from %s\n' "$1"
EOF
chmod +x "$tmp/prefix.sh" "$tmp/path.sh"
if [ ! -s "$tmp/a.txt" ] || [ ! -x "$tmp/prefix.sh" ]; then
    echo "FAIL verify_pre: corpus fixture missing/empty" >&2
    echo "VERIFY PRE 0/1 SKIP 0"
    exit 1
fi
cd "$tmp" || {
    echo "FAIL verify_pre: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY PRE 0/1 SKIP 0"
    exit 1
}

pass=0
fail=0
skip=0

skip_case() {
    echo "SKIP verify_pre/$1: $2"
    skip=$((skip + 1))
}

# judge <name> <want-exit|nonzero> <expected-stdout> <err>
# Expected stdout uses \n escapes, compared byte-exact.
# Reads $tmp/out, $tmp/err and $_code from the caller.
judge() {
    _why=""
    if [ "$2" = nonzero ]; then
        [ "$_code" -ne 0 ] || _why="$_why exit=0,want=nonzero"
    else
        [ "$_code" -eq "$2" ] || _why="$_why exit=$_code,want=$2"
    fi
    printf '%b' "$3" >"$tmp/exp"
    cmp -s "$tmp/exp" "$tmp/out" || _why="$_why stdout-differs"
    if [ "$4" = empty ] && [ -s "$tmp/err" ]; then
        _why="$_why stderr-nonempty"
    fi
    if [ "$4" = nonempty ] && [ ! -s "$tmp/err" ]; then
        _why="$_why stderr-empty"
    fi
    if [ -z "$_why" ]; then
        echo "PASS verify_pre/$1"
        pass=$((pass + 1))
    else
        echo "FAIL verify_pre/$1:$_why"
        echo "--- actual stdout ---"
        cat "$tmp/out"
        echo "--- actual stderr ---"
        cat "$tmp/err"
        echo "--- end ---"
        fail=$((fail + 1))
    fi
}

# check <name> <want-exit|nonzero> <expected-stdout> <err> <args...>
check() {
    _name=$1; _want=$2; _exp=$3; _err=$4
    shift 4
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    judge "$_name" "$_want" "$_exp" "$_err"
}

# check_tool <name> <tool> <want> <expected> <err> <args...>
# SKIP when <tool> is not exec-able where PRG looks it up.
check_tool() {
    _name=$1; _tool=$2; _want=$3; _exp=$4; _err=$5
    shift 5
    if ! tool_path "$_tool" >/dev/null; then
        skip_case "$_name" "$_tool absent from ${PRE_TOOL_DIRS:-/usr/bin:/bin}"
        return
    fi
    check "$_name" "$_want" "$_exp" "$_err" "$@"
}

# check_stdin <name> <want> <expected> <err> <input> <args...>
check_stdin() {
    _name=$1; _want=$2; _exp=$3; _err=$4; _input=$5
    shift 5
    printf '%b' "$_input" | "$PRG" "$@" >"$tmp/out" 2>"$tmp/err"
    _code=$?
    judge "$_name" "$_want" "$_exp" "$_err"
}

# --- --pre -----------------------------------------------------
check_tool pre_cat cat 0 \
    'a.txt:alpha needle\na.txt:gamma needle\n' empty \
    --pre cat needle a.txt
check_tool pre_cat_nomatch cat 1 '' empty \
    --pre cat zzz a.txt
check_tool pre_equals_form cat 0 \
    'a.txt:alpha needle\na.txt:gamma needle\n' empty \
    --pre=cat needle a.txt
# Transformed output is what gets searched: raw text has
# no 'PRE ', and 'alpha' alone must not match unprefixed.
check pre_transform 0 'a.txt:PRE alpha needle\n' empty \
    --pre "$tmp/prefix.sh" 'PRE alpha' a.txt
check pre_transform_raw_hidden 1 '' empty \
    --pre "$tmp/prefix.sh" '^alpha' a.txt
check pre_path_argument 0 'a.txt:needle from a.txt\n' empty \
    --pre "$tmp/path.sh" needle a.txt
check pre_count 0 'a.txt:2\n' empty \
    --pre "$tmp/prefix.sh" -c needle a.txt
check pre_line_number 0 'a.txt:3:PRE gamma needle\n' empty \
    --pre "$tmp/prefix.sh" -n 'gamma' a.txt
# Last --pre wins (single slot overwritten).
check_tool pre_last_wins cat 0 \
    'a.txt:alpha needle\na.txt:gamma needle\n' empty \
    --pre "$tmp/prefix.sh" --pre cat '^alpha|^gamma' a.txt
# --pre-glob: only b.log is preprocessed, a.txt stays raw.
check pre_glob_match 0 \
    'a.txt:alpha needle\na.txt:gamma needle\nb.log:PRE delta needle\n' \
    empty --pre "$tmp/prefix.sh" --pre-glob '*.log' needle a.txt b.log
check pre_glob_no_match_raw 0 \
    'a.txt:alpha needle\na.txt:gamma needle\n' empty \
    --pre "$tmp/prefix.sh" --pre-glob '*.log' needle a.txt
check pre_glob_without_pre 0 \
    'b.log:delta needle\n' empty \
    --pre-glob '*.log' needle b.log
check_stdin pre_stdin_ignored 0 'stdin needle\n' empty \
    'stdin needle\n' --pre "$tmp/prefix.sh" needle
check pre_missing_value 2 '' nonempty --pre
# Error framing is not pinned (see header): no stdout and
# a non-zero exit is the contract both behaviours meet.
check pre_missing_program nonzero '' any \
    --pre /nonexistent-verify-pre-xyz needle a.txt
check_tool pre_failing_program false nonzero '' any \
    --pre false needle a.txt

# --- -z / --search-zip ------------------------------------------
# zip_case <name> <tool> <outfile> <compress-args...>
# Compresses a.txt to <outfile> with <tool>, then -z must
# find both needles under the compressed name. SKIP when
# the tool is absent or fixture compression fails.
zip_case() {
    _name=$1; _tool=$2; _out=$3
    shift 3
    _bin=$(tool_path "$_tool") || {
        skip_case "$_name" "$_tool absent from ${PRE_TOOL_DIRS:-/usr/bin:/bin}"
        return
    }
    if ! "$_bin" "$@" <a.txt >"$_out" 2>/dev/null || [ ! -s "$_out" ]; then
        skip_case "$_name" "$_tool could not build fixture $_out"
        return
    fi
    check "$_name" 0 "$_out:alpha needle\n$_out:gamma needle\n" empty \
        -z needle "$_out"
}

zip_case zip_gz gzip a.txt.gz -c
zip_case zip_tgz gzip bundle.tgz -c
zip_case zip_bz2 bzip2 a.txt.bz2 -c
zip_case zip_xz xz a.txt.xz -c
zip_case zip_zst zstd a.txt.zst -q -c
zip_case zip_lz4 lz4 a.txt.lz4 -q -c
zip_case zip_br brotli a.txt.br -c

# Remaining gz cases reuse the zip_gz fixture; without it
# (gzip absent/failed above) they SKIP rather than fail.
if [ -s a.txt.gz ]; then
    check zip_long_form 0 \
        'a.txt.gz:alpha needle\na.txt.gz:gamma needle\n' empty \
        --search-zip needle a.txt.gz
    check zip_nomatch 1 '' empty -z zzz a.txt.gz
    check zip_count 0 'a.txt.gz:2\n' empty -z -c needle a.txt.gz
    check zip_mixed_plain_and_gz 0 \
        'a.txt.gz:alpha needle\na.txt.gz:gamma needle\nb.log:delta needle\n' \
        empty -z needle a.txt.gz b.log
    cp a.txt.gz UPPER.GZ
    check zip_uppercase_ext 0 \
        'UPPER.GZ:alpha needle\nUPPER.GZ:gamma needle\n' empty \
        -z needle UPPER.GZ
    check zip_no_flag_no_plaintext 1 '' empty needle a.txt.gz
    check_tool pre_on_gz_replaces_zip cat 1 '' empty \
        --pre cat needle a.txt.gz
    # --pre-glob mismatch falls through to -z decompression.
    check_tool pre_glob_mismatch_falls_to_zip cat 0 \
        'a.txt.gz:alpha needle\na.txt.gz:gamma needle\n' empty \
        --pre cat --pre-glob '*.log' -z needle a.txt.gz
    cp a.txt.gz tree/inner.txt.gz
    cp plain.txt tree/plain.txt
    check zip_recursive 0 \
        'tree/inner.txt.gz:alpha needle\ntree/inner.txt.gz:gamma needle\n' \
        empty -z needle tree
else
    for _name in zip_long_form zip_nomatch zip_count \
        zip_mixed_plain_and_gz zip_uppercase_ext \
        zip_no_flag_no_plaintext pre_on_gz_replaces_zip \
        pre_glob_mismatch_falls_to_zip zip_recursive; do
        skip_case "$_name" 'no gzip fixture (gzip absent or failed)'
    done
fi

# Plain files under -z are searched raw, compressed or not
# the extension table decides per file.
check zip_plain_passthrough 0 \
    'a.txt:alpha needle\na.txt:gamma needle\n' empty \
    -z needle a.txt
check_stdin zip_stdin_ignored 0 'stdin needle\n' empty \
    'stdin needle\n' -z needle
# Corrupt archive: no stdout, non-zero exit (header note);
# SKIP only if gzip itself is absent, since then the
# decompressor never runs and the case proves nothing.
check_tool zip_corrupt gzip nonzero '' any -z needle bad.gz

total=$((pass + fail + skip))
echo "VERIFY PRE $pass/$total SKIP $skip"
[ "$fail" -eq 0 ] || exit 1
exit 0
