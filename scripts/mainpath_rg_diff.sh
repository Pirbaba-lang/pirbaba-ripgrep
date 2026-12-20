#!/usr/bin/env bash
# mainpath_rg_diff.sh -- Step 6 main-path differential check vs rg:
# unicode -i folding, large files (>1MiB mmap + 64KiB chunk straddles),
# context across streaming boundaries, binary notice, type filters.
# Fixtures are generated in a tmp dir; nothing is read from tests/.
#
# Usage: PRG=./pirbaba-ripgrep bash scripts/mainpath_rg_diff.sh
# Env: PRG (default ./pirbaba-ripgrep), RG (default rg).
# SKIP (exit 0) if rg is absent; missing PRG is a FAIL.
# Prints PASS/FAIL counts; exit non-zero on any failure.
# Oracle hygiene: rg gets --no-config --color=never --no-heading and
# RIPGREP_CONFIG_PATH is unset for both sides.

set -u
set -f # --type-add globs must not expand against the cwd
unset RIPGREP_CONFIG_PATH

PRG="${PRG:-./pirbaba-ripgrep}"
RG="${RG:-rg}"
pass=0 fail=0

runnable() { case "$1" in */*) [ -f "$1" ] && [ -x "$1" ] ;; *) command -v "$1" >/dev/null 2>&1 ;; esac; }
# Resolve relative paths before cd'ing into the fixture dir.
case "$PRG" in */*) case "$PRG" in /*) ;; *) PRG="$PWD/${PRG#./}" ;; esac ;; esac
case "$RG" in */*) case "$RG" in /*) ;; *) RG="$PWD/${RG#./}" ;; esac ;; esac

if ! runnable "$RG"; then
    echo "SKIP mainpath_rg_diff: reference rg ('$RG') not found"
    exit 0
fi
if ! runnable "$PRG"; then
    echo "FAIL mainpath_rg_diff: PRG not executable: $PRG" >&2
    echo "mainpath_rg_diff: PASS 0 FAIL 1"
    exit 1
fi

tmp="$(mktemp -d)" || { echo "mainpath_rg_diff: PASS 0 FAIL 1"; exit 1; }
tmp="$(CDPATH= cd -- "$tmp" && pwd)" || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || exit 1

# --- fixtures ---------------------------------------------------------------
# Unicode fold pairs: Latin-1, Greek sigma (incl. final sigma), micro/mu,
# long-s, Kelvin, Cyrillic, Cherokee; plus non-folds (sharp-s, dotted I).
printf 'café CAFÉ Café\nΣ σ ς\nµ Μ μ\nſ S s\nK K k\nПРИВЕТ привет\nᎠ ᭰\nstraße\nİstanbul\n' >uni.txt
# Large: 40000 lines x 64B = 2.5MiB; needle at lines 1/10000/20000/30000/40000.
awk 'BEGIN { for (i = 1; i <= 40000; i++) {
    s = sprintf("filler-%06d-", i); while (length(s) < 56) s = s "x"
    printf "%s%s\n", s, (i % 10000 == 0 || i == 1) ? " needle" : "       " } }' >large.txt
# Context groups straddling 64KiB (line 1024 ends at 65536) and 1MiB
# (line 16384 ends at 1048576), plus one at EOF: -B/-A must cross chunks.
awk 'BEGIN { for (i = 1; i <= 16400; i++) {
    s = sprintf("filler-%06d-", i); while (length(s) < 63) s = s "x"
    if (i == 1023 || i == 16383) s = "ctx-before-2"
    if (i == 1024 || i == 16384) s = "ctx-before-1"
    if (i == 1025 || i == 16385) s = "needle-boundary"
    if (i == 1026 || i == 16386) s = "ctx-after-1"
    if (i == 1027 || i == 16387) s = "ctx-after-2"
    print s } }' >boundary.txt
# One 140KB line: matches buried past two chunk refills.
awk 'BEGIN { for (i = 0; i < 70000; i++) printf "x"; printf " needle "
    for (i = 0; i < 70000; i++) printf "x"; print " needle" }' >longline.txt
printf 'a1\na2\nneedle one\na4\na5\na6\nneedle two\na8\n' >ctx.txt
printf 'b1\nb2\nneedle-eof' >eof.txt
# Binary: needle before NUL, after NUL, and NUL first.
printf 'needle before\0tail\n' >bin_before.bin
printf 'head\0needle after\n' >bin_after.bin
printf '\0needle first\n' >bin_first.bin
mkdir bindir types types/sub
printf 'needle text\n' >bindir/text.txt
printf 'needle bin\0x\n' >bindir/data.bin
for f in a.rs b.py c.pyi d.txt e.RS f.md sub/g.rs Makefile Cargo.lock; do
    printf 'needle\n' >"types/$f"
done
for f in uni.txt large.txt boundary.txt longline.txt ctx.txt eof.txt \
         bin_before.bin bin_after.bin bin_first.bin; do
    [ -s "$f" ] || { echo "FAIL fixture: $f" >&2; echo "mainpath_rg_diff: PASS 0 FAIL 1"; exit 1; }
done

# --- harness ----------------------------------------------------------------
# compare <name> <sorted|ordered> <prc> <rrc>: exits equal and <=1 (equal
# failure is not a pass), stderr empty both sides, stdout byte-equal
# (sorted unless order is the behaviour under test: context/streaming).
compare() {
    if [ "$2" = ordered ]; then
        cp prg.out prg.norm; cp rg.out rg.norm
    else
        LC_ALL=C sort prg.out >prg.norm; LC_ALL=C sort rg.out >rg.norm
    fi
    if [ "$3" -le 1 ] && [ "$3" -eq "$4" ] && [ ! -s prg.err ] && [ ! -s rg.err ] \
        && cmp -s prg.norm rg.norm; then
        pass=$((pass + 1)); printf 'ok %d - %s\n' $((pass + fail)) "$1"
    else
        fail=$((fail + 1)); printf 'not ok %d - %s (exit prg=%s rg=%s)\n' $((pass + fail)) "$1" "$3" "$4"
        diff -au rg.norm prg.norm 2>/dev/null | head -c 4096 >&2
        [ -s prg.err ] && { echo '--- prg stderr ---' >&2; head -c 2048 prg.err >&2; }
        [ -s rg.err ] && { echo '--- rg stderr ---' >&2; head -c 2048 rg.err >&2; }
    fi
}
run() { # run <name> <args...>  (sorted)
    n="$1"; shift
    "$PRG" "$@" >prg.out 2>prg.err </dev/null; p=$?
    "$RG" --no-config --color=never --no-heading "$@" >rg.out 2>rg.err </dev/null; r=$?
    compare "$n" sorted "$p" "$r"
}
run_o() { # run_o <name> <args...>  (ordered)
    n="$1"; shift
    "$PRG" "$@" >prg.out 2>prg.err </dev/null; p=$?
    "$RG" --no-config --color=never --no-heading "$@" >rg.out 2>rg.err </dev/null; r=$?
    compare "$n" ordered "$p" "$r"
}
run_stdin() { # run_stdin <name> <input> <args...>  (ordered)
    n="$1"; in="$2"; shift 2
    "$PRG" "$@" >prg.out 2>prg.err <"$in"; p=$?
    "$RG" --no-config --color=never --no-heading "$@" >rg.out 2>rg.err <"$in"; r=$?
    compare "$n" ordered "$p" "$r"
}
run_exit() { # run_exit <name> <args...>: exit + stdout only (stderr wording free)
    n="$1"; shift
    "$PRG" "$@" >prg.out 2>prg.err </dev/null; p=$?
    "$RG" --no-config --color=never --no-heading "$@" >rg.out 2>rg.err </dev/null; r=$?
    if [ "$p" -eq "$r" ] && cmp -s prg.out rg.out; then
        pass=$((pass + 1)); printf 'ok %d - %s\n' $((pass + fail)) "$n"
    else
        fail=$((fail + 1)); printf 'not ok %d - %s (exit prg=%s rg=%s)\n' $((pass + fail)) "$n" "$p" "$r"
    fi
}

# --- unicode -i -------------------------------------------------------------
run 'uni -i: latin-1 café'        -i -H 'CAFÉ' uni.txt
run 'uni -i -F: fixed café'       -i -F -H 'café' uni.txt
run 'uni -i -o: sigma/final'      -i -o -H 'Σ' uni.txt
run 'uni -i -o: micro/mu'         -i -o -H 'µ' uni.txt
run 'uni -i -o: long-s'           -i -o -H 'ſ' uni.txt
run 'uni -i -o: kelvin'           -i -o -H 'K' uni.txt
run 'uni -i: cyrillic'            -i -H 'привет' uni.txt
run 'uni -i -o: cherokee'         -i -o -H 'Ꭰ' uni.txt
run 'uni -i: sharp-s is not ss'   -i -H 'STRASSE' uni.txt
run 'uni -i: dotted I is not i'   -i -H 'istanbul' uni.txt
run 'uni sensitive: sigma exact'  -H 'ς' uni.txt

# --- large file / streaming boundary ----------------------------------------
run   'large: -n sparse needles'      -n -H needle large.txt
run   'large: -c'                     -c -H needle large.txt
run   'large: --count-matches'        --count-matches -H needle large.txt
run   'large: -l'                     -l needle large.txt
run_o 'large: -C2 across 64KiB/1MiB' -C 2 -n -H needle-boundary boundary.txt
run_o 'large: -B2 only'               -B 2 -n -H needle-boundary boundary.txt
run_o 'large: -A2 only'               -A 2 -n -H needle-boundary boundary.txt
run_stdin 'stream: stdin -C2 boundary' boundary.txt -C 2 -n needle-boundary
run_stdin 'stream: stdin large -c'     large.txt -c needle
run   'longline: --count-matches'     --count-matches -H needle longline.txt
run   'longline: -o'                  -o -H needle longline.txt
run_stdin 'stream: stdin longline -o' longline.txt -o needle

# --- context ----------------------------------------------------------------
run_o 'ctx: -C1 disjoint groups'  -C 1 -n -H needle ctx.txt
run_o 'ctx: -C2 overlapping'      -C 2 -n -H needle ctx.txt
run_o 'ctx: -A0/-B0 plain'       -A 0 -B 0 -n -H needle ctx.txt
run_o 'ctx: -B2 at EOF no-nl'    -B 2 -n -H needle-eof eof.txt
run_stdin 'ctx: stdin -C1'        ctx.txt -C 1 -n needle

# --- binary notice ----------------------------------------------------------
run_o 'bin: explicit, needle before NUL' -H needle bin_before.bin
run_o 'bin: explicit, needle after NUL'  -H needle bin_after.bin
run_o 'bin: explicit, NUL first'         -H needle bin_first.bin
run_o 'bin: explicit auto no-name'       needle bin_before.bin
run_o 'bin: explicit -n still notice'    -n -H needle bin_before.bin
run_o 'bin: explicit -l'                 -l needle bin_before.bin
run_o 'bin: explicit -c'                 -c -H needle bin_before.bin
run_o 'bin: explicit -a prints line'     -a -H needle bin_before.bin
run   'bin: recursive skips binary'       --no-ignore needle bindir
run   'bin: recursive --binary notice'    --no-ignore --binary needle bindir
run_stdin 'bin: stdin notice'             bin_before.bin needle
run_o 'bin: no match, no notice'         -H zzzqqqnomatch bin_before.bin

# --- type filters -----------------------------------------------------------
run 'types: -t rust'              --no-ignore -t rust needle types
run 'types: -T rust'              --no-ignore -T rust needle types
run 'types: --type-not rust'      --no-ignore --type-not rust needle types
run 'types: -t py -t md'          --no-ignore -t py -t md needle types
run 'types: -t make (Makefile)'   --no-ignore -t make needle types
run 'types: -t toml (Cargo.lock)' --no-ignore -t toml needle types
run 'types: -t all'               --no-ignore -t all needle types
run 'types: --type-add + -t'      --no-ignore --type-add 'mine:*.txt' -t mine needle types
run 'types: --files -t rust'      --no-ignore --files -t rust types
run 'types: --files -T rust'      --no-ignore --files -T rust types
run_exit 'types: --type-clear then -t rust errors' \
    --no-ignore --type-clear -t rust needle types

echo "mainpath_rg_diff: PASS $pass FAIL $fail"
[ "$fail" -eq 0 ]
