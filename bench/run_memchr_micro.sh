#!/bin/sh
# run_memchr_micro.sh -- Step 17 hit-distance A/B microbench.
# Ek-i run-e prefix 0 (ager SIMD-puro) vs 32/64 hybrid vs 999
# SWAR-puro, hit distance 4/31/63/256/none, len 8192 hot cache.
# Proti case 3 rep, ns/call print hoy; siddhanto docs/BENCH.md
# Step 17 reject rule diye: near-hit >=10% bhalo ar far/no-hit
# <=3% kharap na hole hybrid complexity-r dam nai.
# Usage: PIRBABA_BIN=/path/pirbaba sh bench/run_memchr_micro.sh
# Report-only: timing kokhono gate na, kintu micro program-er
# hit jogfol bhul hole (exit != 0) script fail kore.
set -u
BIN=${PIRBABA_BIN:-pirbaba}
cd "$(dirname "$0")/.." || exit 1
cp bench/memchr_micro.prr src/zz_memchr_micro.prr
trap 'rm -f src/zz_memchr_micro.prr' EXIT
if ! PIRBABA_HOME="${PIRBABA_HOME:-}" "$BIN" build src/zz_memchr_micro.prr /tmp/memchr_micro_bin; then
    echo "FAIL memchr_micro build"
    exit 1
fi
rm -f src/zz_memchr_micro.prr
trap - EXIT

now_ns() { date +%s%N; }

for dist in 4 31 63 256 -1; do
    case $dist in
        4|31) iters=2000000 ;;
        63) iters=1000000 ;;
        256) iters=500000 ;;
        *) iters=200000 ;;
    esac
    for prefix in 0 32 64 999; do
        reps=""
        r=0
        while [ "$r" -lt 3 ]; do
            start=$(now_ns)
            out=$(/tmp/memchr_micro_bin "$prefix" "$dist" "$iters" 8192)
            code=$?
            end=$(now_ns)
            if [ "$code" -ne 0 ]; then
                echo "FAIL memchr_micro prefix=$prefix dist=$dist exit=$code sum=$out"
                exit 1
            fi
            ns=$(( (end - start) / iters ))
            reps="$reps $ns"
            r=$((r + 1))
        done
        echo "memchr_micro dist=$dist prefix=$prefix iters=$iters ns/call reps:$reps"
    done
done
echo "memchr_micro done (hot cache, report-only)"
