#!/bin/sh
# step2_huge_fixture.sh - deterministic huge-file / long-line fixtures
# for pirbaba-ripgrep Step 2 (generalises tests/cases/53_long_line.sh
# and tests/cases/60_huge_file.sh so cases, rg_diff runs and benches
# share one generator instead of re-inlining awk).
#
# Usage:
#   scripts/step2_huge_fixture.sh OUTDIR [HUGE_LINES] [LONG_FILLER_BYTES]
#   scripts/step2_huge_fixture.sh -h | --help
#
# Defaults (identical in shape to cases 53 and 60):
#   HUGE_LINES         360000   (360000 * 56 = 20160000 bytes, ~20MB)
#   LONG_FILLER_BYTES  204800   (200 * 1024 filler bytes before "needle")
#
# Files written into OUTDIR (created if absent; these five names are
# overwritten atomically via temp-file + mv, nothing else is touched):
#
#   huge.txt
#     HUGE_LINES lines, every line exactly 56 bytes including its LF
#     (55 chars + newline), so the file is exactly HUGE_LINES*56 bytes.
#     The literal "hugeneedle" occurs on exactly three lines, all near
#     the end -- lines HUGE_LINES-10, HUGE_LINES-5 and HUGE_LINES-1
#     (1-based; 359990, 359995, 359999 at the default) -- so a scan
#     that stops early, truncates or miscounts cannot report 3.
#     Filler lines never contain "needle" (note "hugeneedle" itself
#     contains "needle", so searching either string finds 3 lines).
#
#   long_line.txt
#     One line: LONG_FILLER_BYTES 'x' bytes, then "needle", then LF.
#     Needle at the very end of a single long line (case 53 shape):
#     catches line-length truncation / fixed line buffers.
#     Size: LONG_FILLER_BYTES + 7 bytes; 1 matching line.
#
#   long_line_start.txt
#     One line: "needle", then LONG_FILLER_BYTES 'x' bytes, then LF.
#     Needle at offset 0 of a long line: catches readers that match
#     only within a first chunk and then lose the rest of the line,
#     and output paths that truncate the printed line.
#     Size: LONG_FILLER_BYTES + 7 bytes; 1 matching line.
#
#   long_line_no_newline.txt
#     One line: LONG_FILLER_BYTES 'x' bytes, then "needle", NO
#     trailing LF. Long line and missing-final-newline combined:
#     the last (only) line must still be searched and printed.
#     Size: LONG_FILLER_BYTES + 6 bytes; 1 matching line.
#
#   boundary_lines.txt
#     20 lines whose lengths (excluding LF) straddle common buffer
#     sizes: 6, 63, 64, 65, 1023, 1024, 1025, 4095, 4096, 4097,
#     8191, 8192, 8193, 16383, 16384, 16385, 65535, 65536, 65537,
#     131072. Each line is 'x' filler ending in "needle", so the
#     needle ends exactly at the stated length and every line
#     matches: 20 matching lines. Catches off-by-one errors at
#     chunk/buffer boundaries (needle split across reads, LF landing
#     on a boundary, etc.).
#
# Output: "key: value" lines on stdout giving the exact expected
# sizes and match counts, so callers can assert against them without
# re-deriving arithmetic. No manifest file is written into OUTDIR:
# a manifest mentioning the needle would itself match a recursive
# search of OUTDIR and pollute the counts.
#
# Determinism: same arguments -> byte-identical files (no randomness,
# no timestamps), so fixtures are comparable across runs and machines.
#
# Limits (guard against accidentally filling a disk from a typo):
#   HUGE_LINES         20 .. 999999      (at most 55999944 bytes;
#                                         the %06d line number in
#                                         huge.txt caps the width)
#   LONG_FILLER_BYTES  1  .. 16777216    (at most 16MiB per long line)
# Numbers are plain decimal without leading zeros (a leading zero
# would be read as octal by shell arithmetic).
#
# Exit codes: 0 = fixtures written and size-checked,
#             1 = generation or size-check failure,
#             2 = usage error.

set -eu

usage() {
    echo "usage: $0 OUTDIR [HUGE_LINES] [LONG_FILLER_BYTES]" >&2
    echo "  defaults: HUGE_LINES=360000 LONG_FILLER_BYTES=204800" >&2
}

if [ $# -eq 1 ]; then
    case $1 in
        -h | --help)
            usage
            exit 0
            ;;
    esac
fi

if [ $# -lt 1 ] || [ $# -gt 3 ]; then
    usage
    exit 2
fi

dir=$1
huge_lines=${2:-360000}
long_filler=${3:-204800}

if [ -z "$dir" ] || [ "$dir" = "/" ]; then
    echo "step2_huge_fixture: OUTDIR must be a non-root path" >&2
    exit 2
fi

# Validate a plain-decimal integer argument: $1 = name, $2 = value,
# $3 = minimum, $4 = maximum.
check_int() {
    case $2 in
        '' | *[!0-9]* | 0?*)
            echo "step2_huge_fixture: $1 is not a plain decimal integer: $2" >&2
            exit 2
            ;;
    esac
    if [ "$2" -lt "$3" ] || [ "$2" -gt "$4" ]; then
        echo "step2_huge_fixture: $1 must be between $3 and $4: $2" >&2
        exit 2
    fi
}

check_int HUGE_LINES "$huge_lines" 20 999999
check_int LONG_FILLER_BYTES "$long_filler" 1 16777216

if [ -e "$dir" ] && [ ! -d "$dir" ]; then
    echo "step2_huge_fixture: OUTDIR exists and is not a directory: $dir" >&2
    exit 2
fi
mkdir -p "$dir"

# Write to temp files inside OUTDIR (same filesystem, so mv is a
# rename) and move into place only once complete: an interrupted run
# never leaves a truncated fixture under its final name.
tmp_huge="$dir/.huge.txt.tmp.$$"
tmp_long="$dir/.long_line.txt.tmp.$$"
tmp_start="$dir/.long_line_start.txt.tmp.$$"
tmp_nonl="$dir/.long_line_no_newline.txt.tmp.$$"
tmp_boundary="$dir/.boundary_lines.txt.tmp.$$"

cleanup() {
    rm -f "$tmp_huge" "$tmp_long" "$tmp_start" "$tmp_nonl" "$tmp_boundary"
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

needle_a=$((huge_lines - 10))
needle_b=$((huge_lines - 5))
needle_c=$((huge_lines - 1))

# --- huge.txt ---------------------------------------------------------
# Needle and filler lines are both exactly 55 chars + LF = 56 bytes:
#   "hugeneedle near end %06d abcdefghijklmnopqrstuvwxyz01"
#   "filler line %06d abcdefghijklmnopqrstuvwxyz0123456789"
# (%06d keeps its width for line numbers up to 999999, which is
# exactly the HUGE_LINES cap, so every line stays 56 bytes.)
awk -v lines="$huge_lines" -v a="$needle_a" -v b="$needle_b" -v c="$needle_c" '
    BEGIN {
        for (i = 1; i <= lines; i++) {
            if (i == a || i == b || i == c)
                printf "hugeneedle near end %06d abcdefghijklmnopqrstuvwxyz01\n", i
            else
                printf "filler line %06d abcdefghijklmnopqrstuvwxyz0123456789\n", i
        }
    }
' >"$tmp_huge"

# --- long lines -------------------------------------------------------
# One awk program, three shapes selected by mode. The filler chunk is
# built by doubling (log steps) to 65536 bytes, then repeated, with a
# substr remainder, so even the 16MiB cap is only ~256 printfs.
gen_long() {
    # $1 = mode: end | start | nonl ; output to stdout
    awk -v filler="$long_filler" -v mode="$1" '
        function emit_filler(n,    chunk, left) {
            chunk = "x"
            while (length(chunk) < 65536) chunk = chunk chunk
            left = n
            while (left >= 65536) {
                printf "%s", chunk
                left -= 65536
            }
            if (left > 0) printf "%s", substr(chunk, 1, left)
        }
        BEGIN {
            if (mode == "start") {
                printf "needle"
                emit_filler(filler)
                printf "\n"
            } else if (mode == "nonl") {
                emit_filler(filler)
                printf "needle"
            } else {
                emit_filler(filler)
                printf "needle\n"
            }
        }
    '
}

gen_long end >"$tmp_long"
gen_long start >"$tmp_start"
gen_long nonl >"$tmp_nonl"

# --- boundary_lines.txt ----------------------------------------------
boundary_lengths="6 63 64 65 1023 1024 1025 4095 4096 4097 8191 8192 8193 16383 16384 16385 65535 65536 65537 131072"

awk -v lengths="$boundary_lengths" '
    function emit_filler(n,    chunk, left) {
        if (n <= 0) return
        chunk = "x"
        while (length(chunk) < 65536) chunk = chunk chunk
        left = n
        while (left >= 65536) {
            printf "%s", chunk
            left -= 65536
        }
        if (left > 0) printf "%s", substr(chunk, 1, left)
    }
    BEGIN {
        count = split(lengths, len, " ")
        for (i = 1; i <= count; i++) {
            emit_filler(len[i] - 6)
            printf "needle\n"
        }
    }
' >"$tmp_boundary"

# --- size checks ------------------------------------------------------
# Guard the fixtures themselves before publishing them: exact byte
# sizes prove no truncation happened during generation.
file_size() {
    size=$(wc -c <"$1")
    printf '%s' "$size" | tr -d '[:space:]'
}

expect_size() {
    # $1 = label, $2 = path, $3 = expected bytes
    actual=$(file_size "$2")
    if [ "$actual" -ne "$3" ]; then
        echo "step2_huge_fixture: $1 is $actual bytes, want $3" >&2
        exit 1
    fi
}

huge_bytes=$((huge_lines * 56))
long_bytes=$((long_filler + 7))
nonl_bytes=$((long_filler + 6))

boundary_lines=0
boundary_bytes=0
for len in $boundary_lengths; do
    boundary_lines=$((boundary_lines + 1))
    boundary_bytes=$((boundary_bytes + len + 1))
done

expect_size huge.txt "$tmp_huge" "$huge_bytes"
expect_size long_line.txt "$tmp_long" "$long_bytes"
expect_size long_line_start.txt "$tmp_start" "$long_bytes"
expect_size long_line_no_newline.txt "$tmp_nonl" "$nonl_bytes"
expect_size boundary_lines.txt "$tmp_boundary" "$boundary_bytes"

# --- publish ----------------------------------------------------------
mv "$tmp_huge" "$dir/huge.txt"
mv "$tmp_long" "$dir/long_line.txt"
mv "$tmp_start" "$dir/long_line_start.txt"
mv "$tmp_nonl" "$dir/long_line_no_newline.txt"
mv "$tmp_boundary" "$dir/boundary_lines.txt"

trap - EXIT INT TERM

echo "dir: $dir"
echo "huge_file: $dir/huge.txt"
echo "huge_lines: $huge_lines"
echo "huge_bytes: $huge_bytes"
echo "huge_needle: hugeneedle"
echo "huge_needle_lines: 3"
echo "huge_needle_line_numbers: $needle_a,$needle_b,$needle_c"
echo "long_filler_bytes: $long_filler"
echo "long_line_file: $dir/long_line.txt"
echo "long_line_bytes: $long_bytes"
echo "long_line_needle_lines: 1"
echo "long_line_start_file: $dir/long_line_start.txt"
echo "long_line_start_bytes: $long_bytes"
echo "long_line_start_needle_lines: 1"
echo "long_line_no_newline_file: $dir/long_line_no_newline.txt"
echo "long_line_no_newline_bytes: $nonl_bytes"
echo "long_line_no_newline_needle_lines: 1"
echo "boundary_file: $dir/boundary_lines.txt"
echo "boundary_lengths: $boundary_lengths"
echo "boundary_lines: $boundary_lines"
echo "boundary_bytes: $boundary_bytes"
echo "boundary_needle_lines: $boundary_lines"
