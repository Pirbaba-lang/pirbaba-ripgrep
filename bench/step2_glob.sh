#!/bin/sh
# step2_glob.sh -- Step 2 glob-filter benchmark (-g/--glob, --iglob).
#
# Times pirbaba-ripgrep walking a generated tree under glob filters, in
# the shared bench style: one verification run first (exit code and
# match count checked), then WARMUP untimed runs, then RUNS timed runs,
# reporting min and mean wall-clock milliseconds. The search itself is
# a fixed-string (-F) needle present once per file, so a case's match
# count is exactly the number of files the glob lets through and the
# timing isolates walking + glob matching, not the regex engine.
#
# Cases (generated tree: DIRS modules, FILES files each under sub/,
# extensions cycling prr/txt/md/rs/log, every second .prr uppercased
# to .PRR so --iglob has something extra to find):
#
#   1. baseline          no glob, every file searched
#   2. include ext       -g '*.prr'              (basename glob)
#   3. exclude ext       -g '!*.log'             (negated glob)
#   4. path glob         -g '**/sub/*.txt'       (** crosses '/')
#   5. include+exclude   -g '*.prr' -g '!file005.*'  (later glob wins)
#   6. iglob             --iglob '*.prr'         (also matches .PRR)
#   7. no-match glob     -g '*.zzz'              (full walk, exit 1)
#
# Expected counts for the generated tree are tallied during generation
# and checked exactly, so a fast-but-wrong glob cannot look good. If a
# reference `rg` is available it is timed on the identical cases (with
# --no-ignore --hidden --threads 1, since the generated tree has no
# ignore files or hidden entries and the comparison is single-threaded
# walking) and held to the same expected counts. Timings are
# informational only, never a pass/fail gate; the script fails only on
# an unexpected exit code or match count (0 = match, 1 = no match,
# 2+ = error). Until Step 2 wires -g/--iglob into the CLI this bench
# is expected to FAIL on the glob cases -- that is the gate working.
#
# Usage:
#   bench/step2_glob.sh [target]
#
#   target   directory to search instead of the generated tree
#            (expected counts then unknown: exit code must be 0 or 1,
#            and prg/rg counts are only reported, not checked)
#
# Env:
#   PRG      path to pirbaba-ripgrep binary  (default: ./pirbaba-ripgrep)
#   RG       reference ripgrep binary, or "none" (default: rg)
#   RUNS     timed runs per case             (default: 10)
#   WARMUP   untimed warmup runs per case    (default: 2)
#   DIRS     modules in the generated tree   (default: 50)
#   FILES    files per module                (default: 20)
#   LINES    lines per generated file        (default: 20)
#   NEEDLE   needle, once per generated file (default: needle)
#   KEEP     1 = keep the generated tree (path is printed)
#
# Run from the repo root, same convention as bench/bench_literal.sh.

set -u

PRG=${PRG:-./pirbaba-ripgrep}
RG=${RG:-rg}
RUNS=${RUNS:-10}
WARMUP=${WARMUP:-2}
DIRS=${DIRS:-50}
FILES=${FILES:-20}
LINES=${LINES:-20}
NEEDLE=${NEEDLE:-needle}
KEEP=${KEEP:-0}
TARGET=""
BENCH_FAIL=0

usage() {
    echo "usage: bench/step2_glob.sh [target]"
    echo "env: PRG RG RUNS WARMUP DIRS FILES LINES NEEDLE KEEP (see header comment)"
}

while [ $# -gt 0 ]; do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --) shift; break ;;
        -*) echo "step2_glob: unknown option: $1" >&2; usage >&2; exit 2 ;;
        *) break ;;
    esac
done
if [ $# -ge 1 ]; then TARGET=$1; shift; fi
if [ $# -gt 0 ]; then
    echo "step2_glob: too many arguments" >&2; usage >&2; exit 2
fi

# Numeric env knobs must be plain non-negative integers.
for _v in "$RUNS" "$WARMUP" "$DIRS" "$FILES" "$LINES"; do
    case $_v in
        ''|*[!0-9]*)
            echo "step2_glob: RUNS/WARMUP/DIRS/FILES/LINES must be integers" >&2
            exit 2 ;;
    esac
done
if [ "$RUNS" -lt 1 ] || [ "$DIRS" -lt 1 ] || [ "$FILES" -lt 1 ] || [ "$LINES" -lt 1 ]; then
    echo "step2_glob: RUNS/DIRS/FILES/LINES must be >= 1" >&2
    exit 2
fi

if [ ! -x "$PRG" ]; then
    echo "step2_glob: PRG is not executable: $PRG" >&2
    echo "step2_glob: build first, or set PRG=/path/to/pirbaba-ripgrep" >&2
    exit 2
fi

TMP=$(mktemp -d) || { echo "step2_glob: mktemp failed" >&2; exit 2; }
cleanup() {
    if [ "$KEEP" != "1" ]; then
        rm -rf "$TMP"
    fi
}
trap cleanup EXIT INT TERM

# Default target: generated tree, needle once per file. Expected match
# counts are tallied here, in the main shell, as files are created.
# -1 means "unknown" (user-supplied target: counts only reported).
GENERATED=0
EXP_ALL=-1; EXP_PRR=-1; EXP_NOTLOG=-1; EXP_SUBTXT=-1
EXP_PRR_EXCL=-1; EXP_IPRR=-1; EXP_NONE=-1
if [ -z "$TARGET" ]; then
    TARGET="$TMP/tree"
    GENERATED=1
    EXP_ALL=0; EXP_PRR=0; EXP_NOTLOG=0; EXP_SUBTXT=0
    EXP_PRR_EXCL=0; EXP_IPRR=0; EXP_NONE=0
    _d=0
    while [ "$_d" -lt "$DIRS" ]; do
        _dir=$(printf '%s/mod%02d/sub' "$TARGET" "$_d")
        mkdir -p "$_dir" || { echo "step2_glob: mkdir failed: $_dir" >&2; exit 2; }
        _f=0
        while [ "$_f" -lt "$FILES" ]; do
            case $(( _f % 5 )) in
                0) if [ $(( _f % 10 )) -eq 0 ]; then _ext=PRR; else _ext=prr; fi ;;
                1) _ext=txt ;;
                2) _ext=md ;;
                3) _ext=rs ;;
                *) _ext=log ;;
            esac
            _name=$(printf 'file%03d.%s' "$_f" "$_ext")
            {
                _l=1
                while [ "$_l" -lt "$LINES" ]; do
                    printf 'filler line %d in %s\n' "$_l" "$_name"
                    _l=$(( _l + 1 ))
                done
                printf '%s in %s\n' "$NEEDLE" "$_name"
            } >"$_dir/$_name" || { echo "step2_glob: cannot write $_dir/$_name" >&2; exit 2; }

            EXP_ALL=$(( EXP_ALL + 1 ))
            case $_ext in
                prr)
                    EXP_PRR=$(( EXP_PRR + 1 ))
                    EXP_IPRR=$(( EXP_IPRR + 1 ))
                    if [ "$_f" -ne 5 ]; then
                        EXP_PRR_EXCL=$(( EXP_PRR_EXCL + 1 ))
                    fi
                    ;;
                PRR) EXP_IPRR=$(( EXP_IPRR + 1 )) ;;
                txt) EXP_SUBTXT=$(( EXP_SUBTXT + 1 )) ;;
            esac
            if [ "$_ext" != "log" ]; then
                EXP_NOTLOG=$(( EXP_NOTLOG + 1 ))
            fi
            _f=$(( _f + 1 ))
        done
        _d=$(( _d + 1 ))
    done
elif [ ! -d "$TARGET" ]; then
    echo "step2_glob: target is not a directory: $TARGET" >&2
    exit 2
fi

# now_ns -- nanosecond wall clock; falls back to whole seconds where
# `date +%N` is unsupported (prints a literal N).
now_ns() {
    _t=$(date +%s%N)
    case $_t in
        *N) echo $(( $(date +%s) * 1000000000 )) ;;
        *)  echo "$_t" ;;
    esac
}

# run_bench <label> <want-exit: 0|1|any> <expected-count|-1> <cmd...>
# One verification run (exit code and, when known, match count checked),
# WARMUP untimed runs, then RUNS timed runs with stdout discarded.
# Every run's exit code is checked when a specific one is wanted.
run_bench() {
    _label=$1; _want=$2; _expected=$3; shift 3

    "$@" >"$TMP/out" 2>"$TMP/err"
    _code=$?
    _matches=$(wc -l <"$TMP/out" | tr -d ' ')
    _ok=1
    if [ "$_code" -ge 2 ]; then _ok=0; fi
    if [ "$_want" != "any" ] && [ "$_code" -ne "$_want" ]; then _ok=0; fi
    if [ "$_expected" -ge 0 ] && [ "$_matches" -ne "$_expected" ]; then _ok=0; fi
    if [ "$_ok" -eq 0 ]; then
        echo "FAIL $_label (exit $_code, want $_want; matches $_matches, expected $_expected)"
        sed 's/^/    /' "$TMP/err" >&2
        BENCH_FAIL=1
        return
    fi

    _i=0
    while [ "$_i" -lt "$WARMUP" ]; do
        "$@" >/dev/null 2>&1
        _code=$?
        if [ "$_want" != "any" ] && [ "$_code" -ne "$_want" ]; then
            echo "FAIL $_label (warmup exit $_code, want $_want)"
            BENCH_FAIL=1
            return
        fi
        _i=$(( _i + 1 ))
    done

    _total=0
    _min=""
    _i=0
    while [ "$_i" -lt "$RUNS" ]; do
        _start=$(now_ns)
        "$@" >/dev/null 2>&1
        _code=$?
        _end=$(now_ns)
        if [ "$_want" != "any" ] && [ "$_code" -ne "$_want" ]; then
            echo "FAIL $_label (timed exit $_code, want $_want)"
            BENCH_FAIL=1
            return
        fi
        _elapsed=$(( _end - _start ))
        if [ "$_elapsed" -lt 0 ]; then _elapsed=0; fi
        _total=$(( _total + _elapsed ))
        if [ -z "$_min" ] || [ "$_elapsed" -lt "$_min" ]; then
            _min=$_elapsed
        fi
        _i=$(( _i + 1 ))
    done

    _min_ms=$(awk -v ns="$_min" 'BEGIN { printf "%.3f", ns / 1000000 }')
    _mean_ms=$(awk -v ns="$_total" -v r="$RUNS" \
        'BEGIN { printf "%.3f", ns / r / 1000000 }')
    printf '%-36s runs=%s min=%s ms mean=%s ms matches=%s\n' \
        "$_label" "$RUNS" "$_min_ms" "$_mean_ms" "$_matches"
}

echo "step2_glob: -g/--glob and --iglob filter bench (-F needle search)"
echo "  prg:    $PRG"
echo "  needle: $NEEDLE"
if [ "$GENERATED" -eq 1 ]; then
    echo "  target: generated tree ($DIRS modules x $FILES files x $LINES lines, needle once per file)"
else
    echo "  target: $TARGET (expected counts unknown)"
fi
echo "  runs:   $RUNS timed + $WARMUP warmup per case"

# With a generated tree every case's outcome is known exactly; with a
# user-supplied target accept match or no-match and only report counts.
if [ "$GENERATED" -eq 1 ]; then
    _hit=0; _miss=1
else
    _hit=any; _miss=any
fi

run_bench "prg baseline (no glob)"      "$_hit"  "$EXP_ALL"      "$PRG" -F "$NEEDLE" "$TARGET"
run_bench "prg -g '*.prr'"              "$_hit"  "$EXP_PRR"      "$PRG" -F -g '*.prr' "$NEEDLE" "$TARGET"
run_bench "prg -g '!*.log'"             "$_hit"  "$EXP_NOTLOG"   "$PRG" -F -g '!*.log' "$NEEDLE" "$TARGET"
run_bench "prg -g '**/sub/*.txt'"       "$_hit"  "$EXP_SUBTXT"   "$PRG" -F -g '**/sub/*.txt' "$NEEDLE" "$TARGET"
run_bench "prg -g '*.prr' -g '!file005.*'" "$_hit" "$EXP_PRR_EXCL" \
    "$PRG" -F -g '*.prr' -g '!file005.*' "$NEEDLE" "$TARGET"
run_bench "prg --iglob '*.prr'"         "$_hit"  "$EXP_IPRR"     "$PRG" -F --iglob '*.prr' "$NEEDLE" "$TARGET"
run_bench "prg -g '*.zzz' (no match)"   "$_miss" "$EXP_NONE"     "$PRG" -F -g '*.zzz' "$NEEDLE" "$TARGET"

# Reference ripgrep on the identical cases, when available. The extra
# flags only neutralise behaviours the generated tree does not exercise
# (ignore files, hidden entries, parallel walking); the glob arguments
# themselves are byte-identical to the prg cases above.
if [ "$RG" != "none" ] && command -v "$RG" >/dev/null 2>&1; then
    run_bench "rg baseline (reference)"       "$_hit"  "$EXP_ALL"      "$RG" --no-ignore --hidden --threads 1 -F "$NEEDLE" "$TARGET"
    run_bench "rg -g '*.prr' (reference)"     "$_hit"  "$EXP_PRR"      "$RG" --no-ignore --hidden --threads 1 -F -g '*.prr' "$NEEDLE" "$TARGET"
    run_bench "rg -g '!*.log' (reference)"    "$_hit"  "$EXP_NOTLOG"   "$RG" --no-ignore --hidden --threads 1 -F -g '!*.log' "$NEEDLE" "$TARGET"
    run_bench "rg -g '**/sub/*.txt' (reference)" "$_hit" "$EXP_SUBTXT" "$RG" --no-ignore --hidden --threads 1 -F -g '**/sub/*.txt' "$NEEDLE" "$TARGET"
    run_bench "rg -g '*.prr' -g '!file005.*' (ref)" "$_hit" "$EXP_PRR_EXCL" \
        "$RG" --no-ignore --hidden --threads 1 -F -g '*.prr' -g '!file005.*' "$NEEDLE" "$TARGET"
    run_bench "rg --iglob '*.prr' (reference)" "$_hit" "$EXP_IPRR"     "$RG" --no-ignore --hidden --threads 1 -F --iglob '*.prr' "$NEEDLE" "$TARGET"
    run_bench "rg -g '*.zzz' (reference)"     "$_miss" "$EXP_NONE"     "$RG" --no-ignore --hidden --threads 1 -F -g '*.zzz' "$NEEDLE" "$TARGET"
else
    echo "  (reference rg not available or RG=none; skipped)"
fi

if [ "$KEEP" = "1" ] && [ "$GENERATED" -eq 1 ]; then
    echo "  generated tree kept at: $TARGET"
fi
if [ "$BENCH_FAIL" -ne 0 ]; then
    echo "step2_glob: FAIL (unexpected exit code or match count above)"
    exit 1
fi
echo "step2_glob: done"
exit 0
