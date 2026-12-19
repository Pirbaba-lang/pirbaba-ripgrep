#!/bin/sh
# gen_corpus.sh - generate a deterministic benchmark corpus for pirbaba-ripgrep.
#
# Usage:
#   gen_corpus.sh DIR [N_FILES] [LINES_PER_FILE] [NEEDLE_EVERY]
#
# Defaults:
#   N_FILES        100
#   LINES_PER_FILE 1000
#   NEEDLE_EVERY   100   (every K-th line contains the word "needle")
#
# The output is fully deterministic: the same arguments always produce
# byte-identical files (no randomness, no timestamps inside the files),
# so benchmark runs are comparable across machines and over time.
#
# Layout: DIR/file_000001.txt ... DIR/file_NNNNNN.txt
# Each line is repeated filler text carrying its file and line numbers,
# which keeps lines distinct (no trivial whole-file deduplication) while
# staying cheap to generate. Needle lines additionally contain the
# literal word "needle", so a search for "needle" must report exactly
# floor(LINES_PER_FILE / NEEDLE_EVERY) matches per file.
set -eu

if [ $# -lt 1 ] || [ $# -gt 4 ]; then
    echo "usage: $0 DIR [N_FILES] [LINES_PER_FILE] [NEEDLE_EVERY]" >&2
    exit 2
fi

dir=$1
n_files=${2:-100}
lines_per_file=${3:-1000}
needle_every=${4:-100}

# Validate that the numeric arguments are positive integers.
for value in "$n_files" "$lines_per_file" "$needle_every"; do
    case $value in
        '' | *[!0-9]*)
            echo "gen_corpus.sh: not a positive integer: $value" >&2
            exit 2
            ;;
    esac
    if [ "$value" -eq 0 ]; then
        echo "gen_corpus.sh: value must be at least 1: $value" >&2
        exit 2
    fi
done

mkdir -p "$dir"

f=1
while [ "$f" -le "$n_files" ]; do
    # Zero-padded file name, built with printf so ordering is stable
    # for up to 999999 files.
    name=$(printf 'file_%06d.txt' "$f")
    awk -v file_no="$f" -v lines="$lines_per_file" -v every="$needle_every" '
        BEGIN {
            for (i = 1; i <= lines; i++) {
                if (i % every == 0) {
                    printf "file %d line %d the quick brown fox finds the needle in the haystack %d\n", file_no, i, i * 7919 % 100000
                } else {
                    printf "file %d line %d the quick brown fox jumps over the lazy dog %d\n", file_no, i, i * 7919 % 100000
                }
            }
        }
    ' >"$dir/$name"
    f=$((f + 1))
done

needles_per_file=$((lines_per_file / needle_every))
total_needles=$((needles_per_file * n_files))
total_lines=$((lines_per_file * n_files))

echo "corpus: $dir"
echo "files: $n_files"
echo "lines_per_file: $lines_per_file"
echo "total_lines: $total_lines"
echo "needle_every: $needle_every"
echo "needles_per_file: $needles_per_file"
echo "total_needles: $total_needles"
