#!/bin/sh
# verify_parallel.sh -- Step 6 parallel (-j/--threads) verification,
# Step 10 default auto-parallel identity.
#
# Step 10 contract: no -j flag is AUTO (slot 312 init 0), same
# as explicit -j0/--threads=0 and config threads=0; -j1 (or
# config threads=1) is single-threaded, argv overrides config.
# The auto heuristic applies ONLY to auto: collected count < 8
# stays sequential; otherwise effective workers =
# min(cpu_count(), count / 4) with integer division, and
# effective < 2 stays sequential. Explicit N > 1 keeps the old
# dispatch (count > 1, not -q, no heuristic, empty chunks
# allowed, cap 256). --files/stdin/single/-q never spawn, as
# before. Output identity cannot observe how many workers
# actually spawned, so the cases below pin determinism under
# the default (byte-identical to -j1 on the big tree, three-way
# -j1/default/-j0, small-tree default, config threads=1); the
# heuristic itself is pinned by the dispatch code in
# src/main.prr run_search, not by timing here.
#
# Unlike upstream rg (per-file blocks in nondeterministic order
# under -jN), pirbaba-ripgrep collects + sorts paths, splits them
# into contiguous per-worker chunks, captures each worker's output
# and merges the captures in chunk order (src/main.prr:
# run_parallel). So the contract pinned here is stronger than
# set-equality: for every case, -j2 / -j7 (uneven chunks over 37
# files) / --threads=8 / -j0 (auto) stdout and stderr must be
# BYTE-IDENTICAL to -j1, with the same exit code. A dropped,
# duplicated, reordered or interleaved per-file block, a lost
# heading/context separator at a chunk boundary, or a stats/json
# aggregate that double-counts a worker all fail here.
#
# Byte-identity alone could pass with both sides empty/wrong, so
# the main modes also pin hardcoded line counts, and -c /
# --count-matches pin the summed totals. Corpus: 37 generated
# files in 3 subdirs (0-4 needle lines each, some lines with two
# occurrences, some NEEDLE-uppercase lines, filler), plus an
# empty file and a no-trailing-LF needle file; separate binary
# and unreadable fixtures are identity-only (their exact output
# is another slice's contract). Also pinned: -j forms (-jN,
# -j N, --threads N, --threads=N, -j0, last-wins, no flag =
# default auto, config threads=1),
# -j64 (more workers than files: empty chunks), repeated -j8
# runs (race stress), --sortr with -j, explicit-file and
# single-file paths, missing-path exit 2, -q, and invalid values
# (-j abc, -j-1, --threads=257 over the 256 cap, missing value)
# as exit 2 with empty stdout and non-empty stderr.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_parallel.sh
#   sh scripts/verify_parallel.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# RIPGREP_CONFIG_PATH is unset so a caller's config cannot
# change what is measured.
#
# Exit status: 0 = all cases passed, 1 = any case failed or
# binary missing/not executable, 2 = usage error. Last line is
# always:  VERIFY PARALLEL <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_parallel.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_parallel: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_parallel.sh [PRG]" >&2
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
            echo "FAIL verify_parallel: PRG binary not executable: $PRG" >&2
            echo "VERIFY PARALLEL 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_parallel: PRG binary not found: $PRG" >&2
            echo "VERIFY PARALLEL 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-parallel.XXXXXX") || {
    echo "FAIL verify_parallel: cannot create temp dir" >&2
    echo "VERIFY PARALLEL 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_parallel: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY PARALLEL 0/1"
    exit 1
}
# Restore the unreadable fixture's mode so rm -rf cannot be
# blocked by it on strict setups.
trap 'chmod -R u+rwX "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# --- corpus ---------------------------------------------------------------
# Track the exact totals while generating: match_lines (lines
# containing "needle"), occurrences (needle substrings),
# files_with / files_without, upper_lines (NEEDLE-only lines).
mkdir -p "$tmp/tree/a" "$tmp/tree/b" "$tmp/tree/c" "$tmp/bin" "$tmp/perm" || {
    echo "FAIL verify_parallel: cannot create corpus dirs" >&2
    echo "VERIFY PARALLEL 0/1"
    exit 1
}
match_lines=0 occurrences=0 files_with=0 files_without=0 upper_lines=0
i=1
while [ "$i" -le 37 ]; do
    case $((i % 3)) in
        0) d=a ;; 1) d=b ;; *) d=c ;;
    esac
    f="$tmp/tree/$d/f$(printf '%02d' "$i").txt"
    m=$((i % 5))
    {
        printf 'filler %d head\n' "$i"
        k=1
        while [ "$k" -le "$m" ]; do
            if [ "$k" -eq 1 ] && [ $((i % 4)) -eq 0 ]; then
                printf 'needle file%d line%d needle\n' "$i" "$k"
            else
                printf 'needle file%d line%d\n' "$i" "$k"
            fi
            printf 'filler %d mid %d\n' "$i" "$k"
            k=$((k + 1))
        done
        if [ $((i % 6)) -eq 0 ]; then
            printf 'NEEDLE file%d upper\n' "$i"
        fi
        printf 'filler %d tail\n' "$i"
    } >"$f"
    match_lines=$((match_lines + m))
    occurrences=$((occurrences + m))
    if [ "$m" -ge 1 ] && [ $((i % 4)) -eq 0 ]; then
        occurrences=$((occurrences + 1))
    fi
    if [ "$m" -gt 0 ]; then
        files_with=$((files_with + 1))
    else
        files_without=$((files_without + 1))
    fi
    if [ $((i % 6)) -eq 0 ]; then
        upper_lines=$((upper_lines + 1))
    fi
    i=$((i + 1))
done
: >"$tmp/tree/z_empty.txt"
printf 'needle no trailing newline' >"$tmp/tree/z_nonl.txt"
match_lines=$((match_lines + 1))
occurrences=$((occurrences + 1))
files_with=$((files_with + 1))
files_without=$((files_without + 1))

printf 'needle before nul\0needle after nul\nfiller\n' >"$tmp/bin/blob.bin"
printf 'needle plain\n' >"$tmp/bin/plain.txt"
printf 'needle locked\n' >"$tmp/perm/locked.txt"
printf 'needle open\n' >"$tmp/perm/open.txt"
chmod 000 "$tmp/perm/locked.txt"

cd "$tmp" || {
    echo "FAIL verify_parallel: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY PARALLEL 0/1"
    exit 1
}
# Fixture sanity: the pinned totals must be non-trivial, or the
# identity checks below could pass vacuously.
if [ "$match_lines" -lt 50 ] || [ "$files_with" -lt 20 ] \
    || [ "$files_without" -lt 5 ] || [ "$upper_lines" -lt 3 ]; then
    echo "FAIL verify_parallel: corpus totals too small" \
        "lines=$match_lines with=$files_with without=$files_without" >&2
    echo "VERIFY PARALLEL 0/1"
    exit 1
fi

pass=0
fail=0
lines() { wc -l <"$1" | tr -d '[:space:]'; }

report_fail() { # <name> <detail>
    echo "FAIL verify_parallel/$1: $2"
    echo "--- -j1 stdout (head) ---"; head -n 10 "$tmp/base.out"
    echo "--- variant stdout (head) ---"; head -n 10 "$tmp/out"
    echo "--- variant stderr (head) ---"; head -n 10 "$tmp/err"
    echo "--- end ---"
    fail=$((fail + 1))
}

# check_same <name> <want-exit|-1> <want-lines|-1> <args...>
# Baseline is -j1; every variant must match it byte-for-byte on
# stdout and stderr with the same exit code. want-lines counts
# baseline stdout lines (a final unterminated line is not
# counted by wc -l; cases using it pass -1 or account for it).
check_same() {
    _name=$1 _want=$2 _want_lines=$3
    shift 3
    "$PRG" -j1 "$@" >"$tmp/base.out" 2>"$tmp/base.err" </dev/null
    _base=$?
    if [ "$_want" -ge 0 ] && [ "$_base" -ne "$_want" ]; then
        : >"$tmp/out"; : >"$tmp/err"
        report_fail "$_name" "-j1 exit $_base, expected $_want"
        return
    fi
    if [ "$_want_lines" -ge 0 ] && [ "$(lines "$tmp/base.out")" -ne "$_want_lines" ]; then
        : >"$tmp/out"; : >"$tmp/err"
        report_fail "$_name" \
            "-j1 lines $(lines "$tmp/base.out"), expected $_want_lines"
        return
    fi
    if [ "$_want" -eq 0 ] || [ "$_want" -eq 1 ]; then
        if [ -s "$tmp/base.err" ]; then
            : >"$tmp/out"; cp "$tmp/base.err" "$tmp/err"
            report_fail "$_name" "-j1 stderr not empty on exit $_want"
            return
        fi
    fi
    for _v in -j2 -j7 --threads=8 -j0; do
        "$PRG" "$_v" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
        _code=$?
        if [ "$_code" -ne "$_base" ]; then
            report_fail "$_name" "$_v exit $_code, -j1 exit $_base"
            return
        fi
        if ! cmp -s "$tmp/base.out" "$tmp/out"; then
            report_fail "$_name" \
                "$_v stdout differs from -j1 (lines $(lines "$tmp/out") vs $(lines "$tmp/base.out"))"
            return
        fi
        if ! cmp -s "$tmp/base.err" "$tmp/err"; then
            report_fail "$_name" "$_v stderr differs from -j1"
            return
        fi
    done
    echo "PASS verify_parallel/$_name"
    pass=$((pass + 1))
}

# check_form <name> <variant-words> <args...>
# One explicit -j spelling (word-split on purpose) vs -j1,
# on the plain needle search unless args say otherwise.
check_form() {
    _name=$1 _variant=$2
    shift 2
    "$PRG" -j1 "$@" >"$tmp/base.out" 2>"$tmp/base.err" </dev/null
    _base=$?
    # shellcheck disable=SC2086
    "$PRG" $_variant "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_base" ] && [ "$_base" -eq 0 ] \
        && cmp -s "$tmp/base.out" "$tmp/out" \
        && cmp -s "$tmp/base.err" "$tmp/err" \
        && [ "$(lines "$tmp/out")" -eq $match_lines ]; then
        echo "PASS verify_parallel/$_name"
        pass=$((pass + 1))
    else
        report_fail "$_name" \
            "'$_variant' exit $_code vs -j1 $_base, lines $(lines "$tmp/out") vs $match_lines"
    fi
}

# check_err <name> <args...>: exit 2, empty stdout, stderr set.
check_err() {
    _name=$1
    shift
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    : >"$tmp/base.out"
    if [ "$_code" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ]; then
        echo "PASS verify_parallel/$_name"
        pass=$((pass + 1))
    else
        report_fail "$_name" \
            "exit $_code, expected 2 with empty stdout and non-empty stderr"
    fi
}

# --- output modes: identity + pinned counts -------------------------------
# z_nonl.txt's match has no trailing LF in the file, but prg
# terminates printed match lines with LF (wired_cases
# stream_file_no_trailing_newline), so wc -l sees match_lines.
check_same plain        0 $match_lines 'needle' tree
check_same line_numbers 0 $match_lines -n 'needle' tree
check_same count        0 "$files_with" -c 'needle' tree
check_same count_matches 0 "$files_with" --count-matches 'needle' tree
check_same files_with   0 "$files_with" -l 'needle' tree
check_same files_without 0 "$files_without" --files-without-match 'needle' tree
check_same only_matching 0 "$occurrences" -o 'needle' tree
check_same fixed_icase  0 $((match_lines + upper_lines)) \
    -i -F 'NEEDLE' tree
check_same regex        0 -1 'nee+dle file[0-9]+ line[0-9]+' tree
check_same invert       0 -1 -v 'needle' tree
check_same context      0 -1 -C 1 'needle' tree
check_same heading      0 -1 --heading -n 'needle' tree
check_same json         0 -1 --json 'needle' tree
check_same stats        0 $((match_lines + 4)) --stats 'needle' tree
check_same max_count    0 $files_with -m 1 'needle' tree
check_same sortr_path   0 $match_lines --sortr path 'needle' tree
check_same no_match     1 0 'zzz_no_such_needle' tree
check_same quiet_match  0 0 -q 'needle' tree
check_same quiet_nomatch 1 0 -q 'zzz_no_such_needle' tree

# --- path shapes ------------------------------------------------------------
check_same explicit_files_reversed 0 -1 'needle' \
    tree/b/f37.txt tree/a/f03.txt tree/b/f01.txt tree/z_nonl.txt
check_same single_file  0 -1 'needle' tree/b/f01.txt
check_same two_dirs     0 -1 'needle' tree/a tree/c
check_same missing_path 2 -1 'needle' tree no_such_path_xyz
check_same binary_dir   -1 -1 'needle' bin
check_same unreadable_dir -1 -1 'needle' perm

# --- summed counts at -j8 (both-sides-wrong guard) --------------------------
"$PRG" -j8 -c 'needle' tree >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
_sum=$(awk -F: '{ s += $NF } END { print s + 0 }' "$tmp/out")
: >"$tmp/base.out"
if [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] && [ "$_sum" -eq "$match_lines" ]; then
    echo "PASS verify_parallel/count_sum_j8"
    pass=$((pass + 1))
else
    report_fail count_sum_j8 "exit $_code, -c sum $_sum, expected $match_lines"
fi
"$PRG" -j8 --count-matches 'needle' tree >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
_sum=$(awk -F: '{ s += $NF } END { print s + 0 }' "$tmp/out")
if [ "$_code" -eq 0 ] && [ ! -s "$tmp/err" ] && [ "$_sum" -eq "$occurrences" ]; then
    echo "PASS verify_parallel/count_matches_sum_j8"
    pass=$((pass + 1))
else
    report_fail count_matches_sum_j8 \
        "exit $_code, --count-matches sum $_sum, expected $occurrences"
fi

# --- -j spellings, last-wins, more workers than files, repeats --------------
check_form form_attached   '-j2'          'needle' tree
check_form form_spaced     '-j 2'         'needle' tree
check_form form_long       '--threads 2'  'needle' tree
check_form form_long_eq    '--threads=2'  'needle' tree
check_form form_auto       '-j0'          'needle' tree
check_form form_auto_long  '--threads=0'  'needle' tree
check_form form_last_wins  '-j8 -j2'     'needle' tree
check_form form_no_flag    ''             'needle' tree
check_form workers_gt_files '-j64'       'needle' tree
i=1
while [ "$i" -le 5 ]; do
    check_form "repeat_j8_$i" '-j8' 'needle' tree
    i=$((i + 1))
done
i=1
while [ "$i" -le 3 ]; do
    check_form "repeat_j64_$i" '-j64' 'needle' tree
    i=$((i + 1))
done

# --- Step 10 default auto: identity vs -j1 / -j0 / config 1 -----------------
# Big tree (39 collected paths, over the count < 8 sequential
# threshold): no flag must be byte-identical to -j1.
check_form step10_default_big_identity '' 'needle' tree
# Three-way: -j1, default (no flag) and explicit -j0 auto all
# byte-identical on stdout/stderr with the same exit code.
"$PRG" -j1 'needle' tree >"$tmp/base.out" 2>"$tmp/base.err" </dev/null
_base=$?
"$PRG" 'needle' tree >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
"$PRG" -j0 'needle' tree >"$tmp/out2" 2>"$tmp/err2" </dev/null
_code2=$?
if [ "$_base" -eq 0 ] && [ "$_code" -eq 0 ] && [ "$_code2" -eq 0 ] \
    && cmp -s "$tmp/base.out" "$tmp/out" \
    && cmp -s "$tmp/base.out" "$tmp/out2" \
    && cmp -s "$tmp/base.err" "$tmp/err" \
    && cmp -s "$tmp/base.err" "$tmp/err2" \
    && [ "$(lines "$tmp/out")" -eq $match_lines ]; then
    echo "PASS verify_parallel/step10_j1_default_j0_identity"
    pass=$((pass + 1))
else
    report_fail step10_j1_default_j0_identity \
        "exits -j1=$_base default=$_code -j0=$_code2, lines $(lines "$tmp/out") vs $match_lines"
fi
# Small tree: 7 files is under the auto threshold (sequential
# branch); default and -j0 still byte-identical to -j1.
mkdir -p "$tmp/small"
i=1
while [ "$i" -le 7 ]; do
    printf 'needle small%d\nfiller\n' "$i" >"$tmp/small/s$i.txt"
    i=$((i + 1))
done
"$PRG" -j1 'needle' small >"$tmp/base.out" 2>"$tmp/base.err" </dev/null
_base=$?
"$PRG" 'needle' small >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
"$PRG" -j0 'needle' small >"$tmp/out2" 2>"$tmp/err2" </dev/null
_code2=$?
if [ "$_base" -eq 0 ] && [ "$_code" -eq 0 ] && [ "$_code2" -eq 0 ] \
    && cmp -s "$tmp/base.out" "$tmp/out" \
    && cmp -s "$tmp/base.out" "$tmp/out2" \
    && cmp -s "$tmp/base.err" "$tmp/err" \
    && cmp -s "$tmp/base.err" "$tmp/err2" \
    && [ "$(lines "$tmp/out")" -eq 7 ]; then
    echo "PASS verify_parallel/step10_default_small_identity"
    pass=$((pass + 1))
else
    report_fail step10_default_small_identity \
        "exits -j1=$_base default=$_code -j0=$_code2, lines $(lines "$tmp/out") vs 7"
fi
# Config threads=1 forces single even with no argv -j: output
# byte-identical to explicit -j1 on the big tree.
printf -- '--threads=1\n' >"$tmp/cfg_one"
"$PRG" -j1 'needle' tree >"$tmp/base.out" 2>"$tmp/base.err" </dev/null
_base=$?
RIPGREP_CONFIG_PATH="$tmp/cfg_one" "$PRG" 'needle' tree \
    >"$tmp/out" 2>"$tmp/err" </dev/null
_code=$?
if [ "$_base" -eq 0 ] && [ "$_code" -eq 0 ] \
    && cmp -s "$tmp/base.out" "$tmp/out" \
    && cmp -s "$tmp/base.err" "$tmp/err" \
    && [ "$(lines "$tmp/out")" -eq $match_lines ]; then
    echo "PASS verify_parallel/step10_config_threads1_identity"
    pass=$((pass + 1))
else
    report_fail step10_config_threads1_identity \
        "exits -j1=$_base config1=$_code, lines $(lines "$tmp/out") vs $match_lines"
fi

# --- invalid values -----------------------------------------------------------
check_err invalid_alpha   -j abc 'needle' tree
check_err invalid_negative -j-1 'needle' tree
check_err invalid_over_cap --threads=257 'needle' tree
check_err invalid_missing_value --threads
check_err invalid_missing_short -j

total=$((pass + fail))
echo "VERIFY PARALLEL $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
