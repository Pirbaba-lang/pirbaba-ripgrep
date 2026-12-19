#!/bin/sh
# step3_mmap.sh -- Step 3 mmap vs read-path benchmark, one huge file.
#
# Question: on a single huge file (far above the 64 KiB mmap threshold
# in src/st3_mmap_probe.prr), what does the mmap path buy over the
# read path, for pirbaba-ripgrep and for reference rg?
#
# Variants timed, all on the identical file with identical pattern:
#   prg --mmap      prg --no-mmap
#   rg  --mmap      rg  --no-mmap     (only when rg is available)
# The flag names are ripgrep's; Step 3 prg is expected to mirror them.
# If a build does not support a flag, the correctness gate below fails
# and no timing is printed for that case -- a usage error is never
# timed and dressed up as a fast search. Override MMAP_FLAG /
# NO_MMAP_FLAG if the prg spelling ever differs (single flag token).
#
# Cases (both fixed-string, -F, so regex cost stays out of the way):
#   1. sparse-needle  "needle_huge" planted every NEEDLE_EVERY lines:
#                     full scan, tiny output, exit 0.
#   2. absent-needle  needle not in the file: pure scan/reject, no
#                     output at all, exit 1. The cleanest read-vs-mmap
#                     comparison, since nothing is printed.
# Output cost is negligible by design in both cases; this bench
# measures getting bytes in front of the searcher (read+copy vs
# page-faulting a mapping), not printing. Dense-match output cost is
# a different workload (docs/BENCH.md) and is not claimed here.
#
# Correctness gate, before any timing (docs/BENCH.md section 5):
# every variant must exit with the expected code and print exactly
# the expected number of matching lines, and within each tool the
# --mmap and --no-mmap stdout must be byte-identical (cmp). The two
# paths returning different bytes is a bug, not a benchmark result.
# prg output is not byte-compared against rg output: display format
# is a parity item, counts and exit codes are the gate here.
#
# Method (docs/BENCH.md): warm page cache (this is NOT a cold-cache
# measurement; dropping caches needs privileges and is a different
# experiment), whole-process wall clock including startup, stdout to
# /dev/null while timing, variants interleaved round-robin with the
# starting variant rotated each round so machine drift is spread
# across paths instead of gifted to one. Median is the primary
# figure; min/max/mean are shown beside it. Defaults (RUNS=5,
# WARMUP=1) are for a quick look -- raise to RUNS>=10, WARMUP>=3 for
# numbers worth publishing, on a quiet named machine.
#
# Ratios printed, direction always in words:
#   read/mmap per tool   > 1.00 means mmap was faster (read took
#                        longer); < 1.00 means mmap was slower.
#   prg/rg per path      > 1.00 means prg slower on that path.
# A ratio near 1.00 within the min/max spread is indistinguishable,
# not a win for either path. Whatever is measured is what is printed.
#
# Usage:
#   bench/step3_mmap.sh [target-file]
#   PRG=./pirbaba-ripgrep RUNS=10 WARMUP=3 bench/step3_mmap.sh
#
#   target-file  search this existing file instead of generating one.
#                Only the sparse case runs (the absent needle cannot
#                be guaranteed absent in a foreign file), with the
#                match count taken from the gate runs themselves:
#                all variants must still agree on count and exit
#                code, and mmap/read stdout must still be identical.
#                For the comparison to mean anything the file should
#                be huge (>> 64 KiB) and contain "needle_huge", or
#                set NEEDLE to a sparse string it does contain.
#
# Env:
#   PRG          pirbaba-ripgrep binary     (default: ./pirbaba-ripgrep)
#   RG           reference ripgrep, or none (default: rg)
#   RUNS         timed runs per variant     (default: 5)
#   WARMUP       untimed warmup rounds      (default: 1)
#   LINES        lines in generated file    (default: 1000000,
#                                            ~54 MB at ~54 bytes/line)
#   NEEDLE_EVERY plant needle every K lines (default: 100000)
#   NEEDLE       sparse needle string       (default: needle_huge)
#   MMAP_FLAG    flag forcing mmap path     (default: --mmap)
#   NO_MMAP_FLAG flag forcing read path     (default: --no-mmap)
#   KEEP         1 = keep generated file    (default: 0)
#
# Exit codes: 0 = bench completed, or SKIP when the prg binary is
# missing (mirroring bench/run_bench.sh: nothing to measure is not a
# failure, and no number is invented); 1 = correctness gate failed,
# timings invalid; 2 = usage/setup error. Timings themselves are
# informational, never a pass/fail gate; CI judges correctness.
#
# Run from the repo root, same convention as bench/step2_nomatch.sh.

set -u

PRG=${PRG:-./pirbaba-ripgrep}
RG=${RG:-rg}
RUNS=${RUNS:-5}
WARMUP=${WARMUP:-1}
LINES=${LINES:-1000000}
NEEDLE_EVERY=${NEEDLE_EVERY:-100000}
NEEDLE=${NEEDLE:-needle_huge}
MMAP_FLAG=${MMAP_FLAG:---mmap}
NO_MMAP_FLAG=${NO_MMAP_FLAG:---no-mmap}
KEEP=${KEEP:-0}
ABSENT=zzz_absent_needle_zzz
TARGET=""
BENCH_FAIL=0

usage() {
    echo "usage: bench/step3_mmap.sh [target-file]"
    echo "env: PRG RG RUNS WARMUP LINES NEEDLE_EVERY NEEDLE MMAP_FLAG NO_MMAP_FLAG KEEP (see header comment)"
}

while [ $# -gt 0 ]; do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --) shift; break ;;
        -*) echo "step3_mmap: unknown option: $1" >&2; usage >&2; exit 2 ;;
        *) break ;;
    esac
done
if [ $# -ge 1 ]; then TARGET=$1; shift; fi
if [ $# -gt 0 ]; then
    echo "step3_mmap: too many arguments" >&2; usage >&2; exit 2
fi

for _v in "$RUNS" "$WARMUP" "$LINES" "$NEEDLE_EVERY"; do
    case $_v in
        ''|*[!0-9]*)
            echo "step3_mmap: RUNS/WARMUP/LINES/NEEDLE_EVERY must be integers" >&2
            exit 2 ;;
    esac
done
if [ "$RUNS" -lt 1 ] || [ "$LINES" -lt 1 ] || [ "$NEEDLE_EVERY" -lt 1 ]; then
    echo "step3_mmap: RUNS, LINES and NEEDLE_EVERY must be >= 1" >&2
    exit 2
fi
if [ "$NEEDLE_EVERY" -gt "$LINES" ]; then
    echo "step3_mmap: NEEDLE_EVERY ($NEEDLE_EVERY) must be <= LINES ($LINES), else the generated file has no needle" >&2
    exit 2
fi
case $KEEP in
    0|1) ;;
    *) echo "step3_mmap: KEEP must be 0 or 1 (got: $KEEP)" >&2; exit 2 ;;
esac
# Flags are passed as one quoted argument; refuse anything that is
# not a plain long-flag token so a stray value cannot smuggle in
# extra options or a pattern.
for _f in "$MMAP_FLAG" "$NO_MMAP_FLAG"; do
    case $_f in
        --*[!a-z-]*|--)
            echo "step3_mmap: flag must be a plain --long-flag token (got: $_f)" >&2
            exit 2 ;;
        --[a-z]*)
            ;;
        *)
            echo "step3_mmap: flag must be a plain --long-flag token (got: $_f)" >&2
            exit 2 ;;
    esac
done
if [ "$MMAP_FLAG" = "$NO_MMAP_FLAG" ]; then
    echo "step3_mmap: MMAP_FLAG and NO_MMAP_FLAG are identical ($MMAP_FLAG); nothing to compare" >&2
    exit 2
fi

if [ ! -x "$PRG" ]; then
    echo "SKIP: PRG binary not found or not executable: $PRG"
    echo "      build it first, or point PRG at the binary: PRG=/path/to/prg $0"
    exit 0
fi

RG_AVAILABLE=0
if [ "$RG" != "none" ] && command -v "$RG" >/dev/null 2>&1; then
    RG_AVAILABLE=1
fi

TMP=$(mktemp -d) || { echo "step3_mmap: mktemp failed" >&2; exit 2; }
cleanup() {
    if [ "$KEEP" != "1" ]; then
        rm -rf "$TMP"
    fi
}
trap cleanup EXIT INT TERM

# Generated huge file: deterministic, ~54 bytes/line, needle planted
# on every NEEDLE_EVERY-th line and nowhere else (filler lines never
# contain the needle or the absent string), so the expected sparse
# count is exactly LINES / NEEDLE_EVERY (integer division).
GENERATED=0
EXPECTED_SPARSE=-1
if [ -z "$TARGET" ]; then
    TARGET="$TMP/huge.txt"
    GENERATED=1
    EXPECTED_SPARSE=$((LINES / NEEDLE_EVERY))
    awk -v n="$LINES" -v k="$NEEDLE_EVERY" -v needle="$NEEDLE" 'BEGIN {
        for (i = 1; i <= n; i++) {
            if (i % k == 0)
                printf "line%07d %s planted sparse marker in huge file\n", i, needle
            else
                printf "line%07d the quick brown fox jumps over the lazy dog\n", i
        }
    }' >"$TARGET" || { echo "step3_mmap: corpus generation failed" >&2; exit 2; }
elif [ ! -f "$TARGET" ]; then
    echo "step3_mmap: target is not a file: $TARGET" >&2
    exit 2
fi

FILE_BYTES=$(wc -c <"$TARGET" | tr -d ' ')
FILE_LINES=$(wc -l <"$TARGET" | tr -d ' ')

# now_ns -- nanosecond wall clock; falls back to whole seconds where
# `date +%N` is unsupported (prints a literal N).
now_ns() {
    _t=$(date +%s%N 2>/dev/null)
    case $_t in
        ''|*[!0-9]*) echo $(( $(date +%s) * 1000000000 )) ;;
        *)           echo "$_t" ;;
    esac
}

# exec_variant <id> <pattern> -- the one place variant command lines
# live, so gate, warmup and timed runs are the identical invocation.
exec_variant() {
    case $1 in
        prg_mmap) "$PRG" "$MMAP_FLAG"    -F "$2" "$TARGET" ;;
        prg_read) "$PRG" "$NO_MMAP_FLAG" -F "$2" "$TARGET" ;;
        rg_mmap)  "$RG"  "$MMAP_FLAG"    -F "$2" "$TARGET" ;;
        rg_read)  "$RG"  "$NO_MMAP_FLAG" -F "$2" "$TARGET" ;;
        *) echo "step3_mmap: internal error, unknown variant: $1" >&2; return 2 ;;
    esac
}

variant_label() {
    case $1 in
        prg_mmap) echo "prg $MMAP_FLAG" ;;
        prg_read) echo "prg $NO_MMAP_FLAG" ;;
        rg_mmap)  echo "rg $MMAP_FLAG" ;;
        rg_read)  echo "rg $NO_MMAP_FLAG" ;;
    esac
}

# verify_variant <id> <pattern> <want_code> <want_count>
# want_count -1 means "unknown, record it": the first such variant
# sets GATE_COUNT/GATE_CODE and later variants must match them.
# Stdout is kept in $TMP/out.<id> for the mmap-vs-read cmp.
GATE_COUNT=-1
GATE_CODE=-1
verify_variant() {
    _id=$1; _pat=$2; _want_code=$3; _want_count=$4
    exec_variant "$_id" "$_pat" >"$TMP/out.$_id" 2>"$TMP/err.$_id"
    _code=$?
    _count=$(wc -l <"$TMP/out.$_id" | tr -d ' ')
    if [ "$_want_count" -lt 0 ]; then
        if [ "$GATE_COUNT" -lt 0 ]; then
            GATE_COUNT=$_count
            GATE_CODE=$_code
            _want_count=$_count
            _want_code=$_code
        else
            _want_count=$GATE_COUNT
            _want_code=$GATE_CODE
        fi
    fi
    if [ "$_code" -ne "$_want_code" ] || [ "$_count" -ne "$_want_count" ]; then
        echo "FAIL gate $(variant_label "$_id"): exit $_code, $_count matching lines; expected exit $_want_code, $_want_count lines" >&2
        head -n 20 "$TMP/err.$_id" | sed 's/^/    /' >&2
        BENCH_FAIL=1
        return 1
    fi
    echo "  gate:    $(variant_label "$_id") OK ($_count matching lines, exit $_code)"
    return 0
}

# time_variants <pattern> <want_code> <id...>
# WARMUP untimed rounds then RUNS timed rounds, interleaved across
# variants with the starting variant rotated each round. Per-run
# elapsed ns are appended to $TMP/times.<id>. Every run's exit code
# is checked: a variant that starts erroring mid-bench fails the
# bench instead of contributing a bogus fast time.
time_variants() {
    _pat=$1; _want_code=$2; shift 2
    _ids="$*"
    _round=0
    _total_rounds=$((WARMUP + RUNS))
    while [ "$_round" -lt "$_total_rounds" ]; do
        for _id in $_ids; do
            if [ "$_round" -lt "$WARMUP" ]; then
                exec_variant "$_id" "$_pat" >/dev/null 2>&1
                _code=$?
                if [ "$_code" -ne "$_want_code" ]; then
                    echo "FAIL $(variant_label "$_id") warmup exit $_code, want $_want_code" >&2
                    BENCH_FAIL=1
                    return 1
                fi
            else
                _start=$(now_ns)
                exec_variant "$_id" "$_pat" >/dev/null 2>&1
                _code=$?
                _end=$(now_ns)
                if [ "$_code" -ne "$_want_code" ]; then
                    echo "FAIL $(variant_label "$_id") timed exit $_code, want $_want_code" >&2
                    BENCH_FAIL=1
                    return 1
                fi
                _elapsed=$((_end - _start))
                [ "$_elapsed" -lt 0 ] && _elapsed=0
                echo "$_elapsed" >>"$TMP/times.$_id"
            fi
        done
        # Rotate so no variant always runs first (warmest) or last.
        case $_ids in
            *' '*)
                _first=${_ids%% *}
                _rest=${_ids#* }
                _ids="$_rest $_first"
                ;;
        esac
        _round=$((_round + 1))
    done
    return 0
}

# report_variant <id> -- median/min/max/mean from $TMP/times.<id>,
# median ns stashed in $TMP/median.<id> for the ratio lines.
report_variant() {
    _id=$1
    _stats=$(sort -n "$TMP/times.$_id" | awk '
        { a[NR] = $1; sum += $1 }
        END {
            if (NR % 2 == 1) med = a[(NR + 1) / 2]
            else             med = (a[NR / 2] + a[NR / 2 + 1]) / 2
            printf "%.0f %.3f %.3f %.3f %.3f", med, med / 1000000, \
                a[1] / 1000000, a[NR] / 1000000, sum / NR / 1000000
        }')
    set -- $_stats
    echo "$1" >"$TMP/median.$_id"
    if [ "$1" -gt 0 ]; then
        _mib_s=$(awk -v b="$FILE_BYTES" -v ns="$1" \
            'BEGIN { printf "%.1f", b * 1000000000 / ns / 1048576 }')
    else
        _mib_s="n/a"
    fi
    printf '  %-18s runs=%s median=%s ms min=%s max=%s mean=%s %s MiB/s\n' \
        "$(variant_label "$_id")" "$RUNS" "$2" "$3" "$4" "$5" "$_mib_s"
}

# ratio_line <words> <numerator-id> <denominator-id>
# ratio = median(numerator) / median(denominator); the caller words
# it so the direction is unambiguous next to the number.
ratio_line() {
    _words=$1
    _num=$(cat "$TMP/median.$2")
    _den=$(cat "$TMP/median.$3")
    if [ "$_num" -le 0 ] || [ "$_den" -le 0 ]; then
        echo "  ratio $_words: n/a (a median measured 0 ns -- file too small or clock too coarse; raise LINES/RUNS)"
        return
    fi
    awk -v n="$_num" -v d="$_den" -v w="$_words" 'BEGIN {
        printf "  ratio %s: %.2fx\n", w, n / d
    }'
}

# run_case <label> <pattern> <want_code> <want_count>
run_case() {
    _label=$1; _pat=$2; _want_code=$3; _want_count=$4
    echo
    echo "case $_label: -F '$_pat' on $TARGET"
    GATE_COUNT=-1
    GATE_CODE=-1
    rm -f "$TMP"/times.* "$TMP"/median.* "$TMP"/out.* "$TMP"/err.*

    _ids="prg_mmap prg_read"
    [ "$RG_AVAILABLE" -eq 1 ] && _ids="$_ids rg_mmap rg_read"

    for _id in $_ids; do
        verify_variant "$_id" "$_pat" "$_want_code" "$_want_count" || return 1
    done

    # Same tool, two paths, byte-identical stdout or it is a bug.
    if ! cmp -s "$TMP/out.prg_mmap" "$TMP/out.prg_read"; then
        echo "FAIL gate prg: $MMAP_FLAG and $NO_MMAP_FLAG stdout differ; paths disagree, no timing" >&2
        BENCH_FAIL=1
        return 1
    fi
    echo "  gate:    prg mmap/read stdout byte-identical"
    if [ "$RG_AVAILABLE" -eq 1 ]; then
        if ! cmp -s "$TMP/out.rg_mmap" "$TMP/out.rg_read"; then
            echo "FAIL gate rg: $MMAP_FLAG and $NO_MMAP_FLAG stdout differ; paths disagree, no timing" >&2
            BENCH_FAIL=1
            return 1
        fi
        echo "  gate:    rg mmap/read stdout byte-identical"
    fi

    # For a foreign target file the agreed exit code is the timed
    # expectation; for generated cases it is the known one.
    if [ "$_want_count" -lt 0 ]; then
        _want_code=$GATE_CODE
    fi

    # shellcheck disable=SC2086 # $_ids is a fixed internal word list
    time_variants "$_pat" "$_want_code" $_ids || return 1

    for _id in $_ids; do
        report_variant "$_id"
    done
    ratio_line "prg read/mmap (>1.00 mmap faster, <1.00 mmap slower)" prg_read prg_mmap
    if [ "$RG_AVAILABLE" -eq 1 ]; then
        ratio_line "rg read/mmap (>1.00 mmap faster, <1.00 mmap slower)" rg_read rg_mmap
        ratio_line "prg/rg on mmap path (>1.00 prg slower)" prg_mmap rg_mmap
        ratio_line "prg/rg on read path (>1.00 prg slower)" prg_read rg_read
    fi
    return 0
}

echo "step3_mmap: mmap vs read path, one huge file"
echo "  date:    $(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || echo unknown)"
echo "  machine: $(uname -srm 2>/dev/null || echo unknown)"
echo "  prg:     $PRG"
if [ "$RG_AVAILABLE" -eq 1 ]; then
    echo "  rg:      $(command -v "$RG") ($("$RG" --version 2>/dev/null | head -n 1))"
else
    echo "  rg:      not available or RG=none; prg-only comparison"
fi
if [ "$GENERATED" -eq 1 ]; then
    echo "  file:    generated $TARGET ($FILE_LINES lines, $FILE_BYTES bytes, needle every $NEEDLE_EVERY lines, expected $EXPECTED_SPARSE sparse matches)"
else
    echo "  file:    $TARGET ($FILE_LINES lines, $FILE_BYTES bytes, foreign target: sparse case only)"
fi
echo "  flags:   mmap=$MMAP_FLAG read=$NO_MMAP_FLAG, fixed-string -F, stdout discarded while timing"
echo "  runs:    $RUNS timed + $WARMUP warmup rounds per variant, interleaved/rotated, warm cache"
if [ "$FILE_BYTES" -lt 65536 ]; then
    echo "  note:    file is under the 64 KiB mmap threshold (src/st3_mmap_probe.prr);"
    echo "           an auto path would choose read here, so this says little about huge files"
fi
if [ "$RUNS" -lt 10 ] || [ "$WARMUP" -lt 3 ]; then
    echo "  note:    RUNS/WARMUP below the publishable floor (10/3, docs/BENCH.md); quick-look numbers only"
fi

run_case "sparse-needle" "$NEEDLE" 0 "$EXPECTED_SPARSE"
if [ "$GENERATED" -eq 1 ] && [ "$BENCH_FAIL" -eq 0 ]; then
    run_case "absent-needle" "$ABSENT" 1 0
fi

if [ "$GENERATED" -eq 1 ] && [ "$KEEP" = "1" ]; then
    echo
    echo "generated file kept at: $TARGET"
fi
if [ "$BENCH_FAIL" -ne 0 ]; then
    echo "step3_mmap: FAIL (correctness gate; any timings above are invalid)" >&2
    exit 1
fi
echo
echo "step3_mmap: done (warm-cache medians, this machine and file only; publish as measured)"
exit 0
