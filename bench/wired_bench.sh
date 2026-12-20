#!/bin/sh
# wired_bench.sh -- Step 5 wired-path benchmark: streaming, Unicode
# and memchr/SWAR scan, pirbaba-ripgrep ($PRG) vs reference rg.
#
# Step 4 left streaming chunked search, full Unicode and SIMD/memchr
# as model-only modules. Step 5 wires them into the binary
# (src/stream_reader.prr, src/stream_search.prr, src/unicode_class.prr,
# src/unicode_fold.prr, src/memchr_scan.prr, src/swar_scan.prr). This
# bench measures those wired paths from outside the binary, on
# identical invocations for both tools. It proves nothing about which
# internal path a given run took -- only that the observable search
# is correct (gate below) and how long the whole process took.
#
# Cases (all single-file or stdin, so walk/parallel costs stay out):
#   memchr-sparse     -F needle_wired, planted every 10000 lines in a
#                     haystack full of needlx/needly near-misses:
#                     first-byte candidates everywhere, real matches
#                     sparse. The prefilter/memchr reject path.
#   memchr-absent     -F absent needle sharing the needl prefix:
#                     pure scan, no output, exit 1.
#   memchr-regex      regex needl._wired on the same haystack: regex
#                     search behind a literal prefilter.
#   stream-file       -F needle_wired in a file built so every match
#                     straddles a 64 KiB chunk boundary (the stream
#                     reader's default chunk), plus one 300000-byte
#                     line with the needle at its end, plus a final
#                     line with no trailing newline. A carry bug
#                     loses or doubles a match and fails the gate.
#   stream-stdin      same file fed on stdin (no path argument):
#                     the non-seekable streaming path.
#   unicode-literal   -F Bangla needle in mixed-script text.
#   unicode-class-Lu  ^\p{Lu}\p{L} : uppercase-letter lines only
#                     (Greek, Cyrillic, Latin Extended, Sigma, E-acute).
#   unicode-class-N   \p{N}+ on Bangla-digit lines. Corpus contains
#                     only Nd digits: prg's \p{N} is Nd-only (known
#                     divergence, src/unicode_class.prr), so Nl/No
#                     characters are deliberately absent here and
#                     this case must not be quoted as full-\p{N}
#                     parity.
#   unicode-fold-sigma -i -F final-sigma spelling against Sigma /
#                     sigma / final-sigma lines (the fold special
#                     case in src/unicode_fold.prr).
#   unicode-fold-latin -i -F EMILE-with-acute against three casings.
#   unicode-word      \b<Greek word>\b against the bare word and
#                     letter-glued variants on both sides: Unicode
#                     word-boundary semantics.
#
# Correctness gate before any timing (docs/BENCH.md section 5): both
# tools must exit with the expected code and print exactly the
# expected number of matching lines (counts are known by corpus
# construction, not taken from either tool). A gate failure -- wrong
# count, wrong exit, exit >= 2 (unsupported pattern/flag) -- is a
# FAIL, that case is not timed, and the script exits 1 at the end.
# A usage error is never timed and dressed up as a fast search.
# Cross-tool stdout is not byte-compared: display format is a parity
# item measured elsewhere; count + exit code are the gate here.
#
# Method (docs/BENCH.md): deterministic generated corpora in a temp
# dir (never committed), warm page cache (not a cold-cache claim),
# whole-process wall clock including startup, stdout to /dev/null
# while timing, prg/rg interleaved with the starting tool alternating
# each round so machine drift is spread across both. Median is the
# primary figure; min/max/mean beside it. Ratio = median(prg) /
# median(rg), direction in words. Defaults (RUNS=5, WARMUP=1) are a
# quick look; use RUNS>=10, WARMUP>=3 on a quiet named machine for
# numbers worth publishing. CI timings are smoke checks only.
#
# If rg is unavailable (or RG=none) prg is still gated against the
# known counts and timed alone; ratio is reported n/a. If the prg
# binary is missing the script prints SKIP and exits 0, matching
# bench/run_bench.sh -- build first, then measure.
#
# Usage:
#   bench/wired_bench.sh
#   PRG=./pirbaba-ripgrep RUNS=10 WARMUP=3 bench/wired_bench.sh
#
# Env:
#   PRG      pirbaba-ripgrep binary        (default: ./pirbaba-ripgrep)
#   RG       reference ripgrep, or "none"  (default: rg)
#   RUNS     timed runs per tool per case  (default: 5)
#   WARMUP   untimed warmup runs per case  (default: 1)
#   LINES    lines in the ASCII haystack   (default: 200000)
#   U_LINES  lines in the Unicode corpus   (default: 120000,
#            rounded down to a whole number of 100-line cycles)
#   BLOCKS   64 KiB boundary blocks in the stream corpus (default: 64)
#   KEEP     1 = keep generated corpora and print their dir (default: 0)
#
# Run from the repo root, same convention as the other bench scripts.
# RIPGREP_CONFIG_PATH is unset for both tools so a user config cannot
# change one side's flags.

set -u
unset RIPGREP_CONFIG_PATH

PRG=${PRG:-./pirbaba-ripgrep}
RG=${RG:-rg}
RUNS=${RUNS:-5}
WARMUP=${WARMUP:-1}
LINES=${LINES:-200000}
U_LINES=${U_LINES:-120000}
BLOCKS=${BLOCKS:-64}
KEEP=${KEEP:-0}
BENCH_FAIL=0

usage() {
    echo "usage: bench/wired_bench.sh"
    echo "env: PRG RG RUNS WARMUP LINES U_LINES BLOCKS KEEP (see header)"
}

case ${1:-} in
    '') ;;
    -h|--help) usage; exit 0 ;;
    *) echo "wired_bench: unknown argument: $1" >&2; usage >&2; exit 2 ;;
esac
if [ $# -gt 1 ]; then
    echo "wired_bench: too many arguments" >&2; usage >&2; exit 2
fi

for _v in "$RUNS" "$WARMUP" "$LINES" "$U_LINES" "$BLOCKS"; do
    case $_v in
        ''|*[!0-9]*)
            echo "wired_bench: RUNS/WARMUP/LINES/U_LINES/BLOCKS must be integers" >&2
            exit 2 ;;
    esac
done
# Strip leading zeros: shell arithmetic reads 0200000 as octal (and
# 08 as an error), which would silently corrupt the expected counts.
strip_zeros() {
    _z=$1
    while case $_z in 0?*) true ;; *) false ;; esac; do _z=${_z#0}; done
    printf '%s' "$_z"
}
RUNS=$(strip_zeros "$RUNS")
WARMUP=$(strip_zeros "$WARMUP")
LINES=$(strip_zeros "$LINES")
U_LINES=$(strip_zeros "$U_LINES")
BLOCKS=$(strip_zeros "$BLOCKS")
if [ "$RUNS" -lt 1 ] || [ "$LINES" -lt 10000 ] || [ "$U_LINES" -lt 100 ] || [ "$BLOCKS" -lt 1 ]; then
    echo "wired_bench: need RUNS>=1 LINES>=10000 U_LINES>=100 BLOCKS>=1" >&2
    exit 2
fi
# Unicode corpus is built in exact 100-line cycles; expected counts
# below are per-cycle, so round down rather than guess a remainder.
U_CYCLES=$((U_LINES / 100))
U_LINES=$((U_CYCLES * 100))

if [ ! -x "$PRG" ]; then
    echo "SKIP: PRG binary not found or not executable: $PRG"
    echo "      build it first, or point PRG at the binary: PRG=/path/to/prg $0"
    exit 0
fi
HAVE_RG=0
if [ "$RG" != "none" ] && command -v "$RG" >/dev/null 2>&1; then
    HAVE_RG=1
fi

TMP=$(mktemp -d) || { echo "wired_bench: mktemp failed" >&2; exit 2; }
if [ "$KEEP" = "1" ]; then
    trap 'echo "wired_bench: corpora kept in $TMP"' EXIT
else
    trap 'rm -rf "$TMP"' EXIT
fi
# A signal trap without exit would clean up and then keep running
# against the deleted corpora; exit via the EXIT trap instead.
trap 'exit 130' INT
trap 'exit 143' TERM

ASCII="$TMP/ascii.txt"
UNICODE="$TMP/unicode.txt"
STREAM="$TMP/stream.txt"

# --- corpora (deterministic; counts known by construction) -------------------
# ASCII haystack: needle every 10000 lines; every other line carries
# needlx/needly near-misses so first-byte candidates are dense.
awk -v n="$LINES" 'BEGIN {
    for (i = 1; i <= n; i++) {
        if (i % 10000 == 0)
            printf "line%06d needle_wired in a haystack of ordinary words\n", i
        else
            printf "line%06d needlx needly nnnnnnnn the quick brown fox jumps %d\n", i, i
    }
}' >"$ASCII" || { echo "wired_bench: ascii corpus failed" >&2; exit 2; }
ASCII_MATCHES=$((LINES / 10000))

# Unicode corpus: 100-line cycle, no digits anywhere except the
# Bangla-digit line, so \p{N} and friends have exact known counts.
# Per cycle: Bangla needle 1, sigma casings 3, E-acute casings 3,
# Lu-initial lines 5 (Sigma, E-acute x2, Athens, Moscow),
# Nd-digit lines 1, bare Greek word 1.
awk -v cycles="$U_CYCLES" 'BEGIN {
    for (c = 0; c < cycles; c++) {
        for (i = 0; i < 100; i++) {
            if      (i == 0)  print "বাংলা-সুই এখানে আছে"
            else if (i == 1)  print "ΣΊΣΥΦΟΣ"
            else if (i == 2)  print "σίσυφος"
            else if (i == 3)  print "σίσυφοσ"
            else if (i == 4)  print "Émile"
            else if (i == 5)  print "émile"
            else if (i == 6)  print "ÉMILE"
            else if (i == 7)  print "Αθήνα"
            else if (i == 8)  print "Москва"
            else if (i == 9)  print "১২৩৪৫"
            else if (i == 10) print "λόγος εδώ"
            else if (i == 11) print "xλόγος"
            else if (i == 12) print "λόγοςx"
            else print "সাধারণ লাইন αβγ 中文测试 한국어"
        }
    }
}' >"$UNICODE" || { echo "wired_bench: unicode corpus failed" >&2; exit 2; }

# Stream corpus: each needle starts 3 bytes before a 64 KiB boundary
# and straddles it; then one 300000-byte line ending in the needle;
# then a final needle line with no trailing newline.
awk -v blocks="$BLOCKS" 'BEGIN {
    x = ""; for (j = 0; j < 8192; j++) x = x "x"
    y = ""; for (j = 0; j < 8192; j++) y = y "y"
    pos = 0
    for (b = 1; b <= blocks; b++) {
        target = b * 65536 - 3
        while (pos < target) {
            n = target - pos; if (n > 8192) n = 8192
            printf "%s", substr(x, 1, n); pos += n
        }
        printf "needle_wired\n"; pos += 13
    }
    left = 300000
    while (left > 0) {
        n = left; if (n > 8192) n = 8192
        printf "%s", substr(y, 1, n); left -= n
    }
    printf "needle_wired\n"
    printf "tail needle_wired"
}' >"$STREAM" || { echo "wired_bench: stream corpus failed" >&2; exit 2; }
STREAM_MATCHES=$((BLOCKS + 2))

# --- invocation table ---------------------------------------------------------
# invoke <tool-binary> <case> ; stdout/stderr/exit are the caller's.
# Spelled out per case so the exact command lines are auditable and
# identical for both tools (only the binary differs).
invoke() {
    _bin=$1; _case=$2
    case $_case in
        memchr-sparse)      "$_bin" -F needle_wired "$ASCII" ;;
        memchr-absent)      "$_bin" -F needle_absent "$ASCII" ;;
        memchr-regex)       "$_bin" 'needl._wired' "$ASCII" ;;
        stream-file)        "$_bin" -F needle_wired "$STREAM" ;;
        stream-stdin)       "$_bin" -F needle_wired <"$STREAM" ;;
        unicode-literal)    "$_bin" -F 'বাংলা-সুই' "$UNICODE" ;;
        unicode-class-Lu)   "$_bin" '^\p{Lu}\p{L}' "$UNICODE" ;;
        unicode-class-N)    "$_bin" '\p{N}+' "$UNICODE" ;;
        unicode-fold-sigma) "$_bin" -i -F 'σίσυφος' "$UNICODE" ;;
        unicode-fold-latin) "$_bin" -i -F 'ÉMILE' "$UNICODE" ;;
        unicode-word)       "$_bin" '\bλόγος\b' "$UNICODE" ;;
        *) echo "wired_bench: internal: unknown case $_case" >&2; return 2 ;;
    esac
}

# expected <case> -> sets WANT_COUNT WANT_EXIT
expected() {
    case $1 in
        memchr-sparse|memchr-regex) WANT_COUNT=$ASCII_MATCHES; WANT_EXIT=0 ;;
        memchr-absent)              WANT_COUNT=0; WANT_EXIT=1 ;;
        stream-file|stream-stdin)   WANT_COUNT=$STREAM_MATCHES; WANT_EXIT=0 ;;
        unicode-literal)            WANT_COUNT=$U_CYCLES; WANT_EXIT=0 ;;
        unicode-class-Lu)           WANT_COUNT=$((5 * U_CYCLES)); WANT_EXIT=0 ;;
        unicode-class-N)            WANT_COUNT=$U_CYCLES; WANT_EXIT=0 ;;
        unicode-fold-sigma)         WANT_COUNT=$((3 * U_CYCLES)); WANT_EXIT=0 ;;
        unicode-fold-latin)         WANT_COUNT=$((3 * U_CYCLES)); WANT_EXIT=0 ;;
        unicode-word)               WANT_COUNT=$U_CYCLES; WANT_EXIT=0 ;;
    esac
}

now_ns() {
    _t=$(date +%s%N)
    case $_t in
        *N) echo $(( $(date +%s) * 1000000000 )) ;;
        *)  echo "$_t" ;;
    esac
}

# gate <label> <bin> <case> : one verification run against the known
# count/exit. Returns 0 on pass; prints FAIL detail and returns 1 else.
gate() {
    invoke "$2" "$3" >"$TMP/out" 2>"$TMP/err"
    _code=$?
    _count=$(wc -l <"$TMP/out" | tr -d ' ')
    if [ "$_code" -ne "$WANT_EXIT" ] || [ "$_count" -ne "$WANT_COUNT" ]; then
        echo "FAIL $3 [$1]: exit $_code (want $WANT_EXIT), lines $_count (want $WANT_COUNT)"
        sed 's/^/    /' "$TMP/err" | head -n 5 >&2
        return 1
    fi
    return 0
}

# stats <samples-ns...> : sets MEDIAN_MS MIN_MS MAX_MS MEAN_MS (3 decimals)
stats() {
    _sorted=$(printf '%s\n' "$@" | sort -n)
    set -- $_sorted
    _n=$#
    if [ $((_n % 2)) -eq 1 ]; then
        _mid=$(( (_n + 1) / 2 ))
        _med=$(printf '%s\n' "$@" | awk -v m="$_mid" 'NR == m')
    else
        _med=$(printf '%s\n' "$@" | awk -v m="$_n" \
            'NR == m/2 { a = $1 } NR == m/2 + 1 { print (a + $1) / 2 }')
    fi
    _sum=0
    for _s in "$@"; do _sum=$((_sum + _s)); done
    MEDIAN_MS=$(awk -v ns="$_med" 'BEGIN { printf "%.3f", ns / 1000000 }')
    MIN_MS=$(awk -v ns="$1" 'BEGIN { printf "%.3f", ns / 1000000 }')
    eval "_last=\${$_n}"
    MAX_MS=$(awk -v ns="$_last" 'BEGIN { printf "%.3f", ns / 1000000 }')
    MEAN_MS=$(awk -v ns="$_sum" -v r="$_n" 'BEGIN { printf "%.3f", ns / r / 1000000 }')
}

# --- run ----------------------------------------------------------------------
echo "wired_bench: Step 5 streaming / unicode / memchr vs rg"
echo "  date:    $(date '+%Y-%m-%d %H:%M:%S %z' 2>/dev/null || echo unknown)"
echo "  host:    $(uname -srm 2>/dev/null || echo unknown)"
echo "  prg:     $PRG ($("$PRG" --version 2>/dev/null | head -n 1))"
if [ "$HAVE_RG" -eq 1 ]; then
    echo "  rg:      $RG ($("$RG" --version 2>/dev/null | head -n 1))"
else
    echo "  rg:      not available or RG=none; prg timed alone, ratio n/a"
fi
echo "  corpora: ascii $LINES lines/$(wc -c <"$ASCII" | tr -d ' ') bytes," \
     "unicode $U_LINES lines/$(wc -c <"$UNICODE" | tr -d ' ') bytes," \
     "stream $(wc -c <"$STREAM" | tr -d ' ') bytes ($BLOCKS boundary blocks)"
echo "  runs:    $RUNS timed + $WARMUP warmup per tool per case, interleaved, warm cache"
echo

CASES="memchr-sparse memchr-absent memchr-regex stream-file stream-stdin
unicode-literal unicode-class-Lu unicode-class-N unicode-fold-sigma
unicode-fold-latin unicode-word"

for _case in $CASES; do
    expected "$_case"

    _ok=1
    gate prg "$PRG" "$_case" || _ok=0
    if [ "$HAVE_RG" -eq 1 ]; then
        gate rg "$RG" "$_case" || _ok=0
    fi
    if [ "$_ok" -eq 0 ]; then
        echo "  $_case: not timed (gate failed above)"
        BENCH_FAIL=1
        continue
    fi

    _w=0
    while [ "$_w" -lt "$WARMUP" ]; do
        invoke "$PRG" "$_case" >/dev/null 2>&1
        [ "$HAVE_RG" -eq 1 ] && invoke "$RG" "$_case" >/dev/null 2>&1
        _w=$((_w + 1))
    done

    _prg_samples=""
    _rg_samples=""
    _r=0
    while [ "$_r" -lt "$RUNS" ]; do
        # Alternate which tool runs first each round (AB, BA, AB...)
        # so drift is spread across both, per docs/BENCH.md 7.2.
        if [ $((_r % 2)) -eq 0 ]; then _order="prg rg"; else _order="rg prg"; fi
        for _tool in $_order; do
            if [ "$_tool" = prg ]; then _bin=$PRG
            elif [ "$HAVE_RG" -eq 1 ]; then _bin=$RG
            else continue; fi
            _start=$(now_ns)
            invoke "$_bin" "$_case" >/dev/null 2>&1
            _end=$(now_ns)
            _elapsed=$((_end - _start))
            [ "$_elapsed" -lt 0 ] && _elapsed=0
            if [ "$_tool" = prg ]; then
                _prg_samples="$_prg_samples $_elapsed"
            else
                _rg_samples="$_rg_samples $_elapsed"
            fi
        done
        _r=$((_r + 1))
    done

    # shellcheck disable=SC2086 # sample lists are intentional word lists
    stats $_prg_samples
    _prg_med=$MEDIAN_MS; _prg_min=$MIN_MS; _prg_max=$MAX_MS; _prg_mean=$MEAN_MS
    printf '%-20s matches=%-7s prg median=%s ms (min %s max %s mean %s)' \
        "$_case" "$WANT_COUNT" "$_prg_med" "$_prg_min" "$_prg_max" "$_prg_mean"
    if [ "$HAVE_RG" -eq 1 ]; then
        # shellcheck disable=SC2086
        stats $_rg_samples
        printf ' | rg median=%s ms (min %s max %s mean %s)' \
            "$MEDIAN_MS" "$MIN_MS" "$MAX_MS" "$MEAN_MS"
        awk -v prg="$_prg_med" -v rg="$MEDIAN_MS" 'BEGIN {
            if (rg <= 0) { printf " | ratio n/a (rg median 0 ms; corpus too small)\n"; exit }
            ratio = prg / rg
            word = (ratio > 1) ? "slower" : (ratio < 1) ? "faster" : "equal"
            printf " | ratio %.2fx prg %s\n", ratio, word
        }'
    else
        printf ' | ratio n/a (no rg)\n'
    fi
done

echo
if [ "$BENCH_FAIL" -ne 0 ]; then
    echo "wired_bench: FAIL (gate failure above; those cases were not timed)"
    exit 1
fi
echo "wired_bench: done (all gates passed; ratios are median prg/rg, warm cache)"
exit 0
