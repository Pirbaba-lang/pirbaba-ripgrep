#!/bin/sh
# corpus_stats.sh - print basic stats for a search corpus.
#
# Usage:
#   scripts/corpus_stats.sh [CORPUS_DIR] [NEEDLE]
#   CORPUS=bench/corpus NEEDLE=needle scripts/corpus_stats.sh
#
# Defaults:
#   CORPUS_DIR  $CORPUS, else bench/corpus if present, else corpus if
#               present, else tests/corpus if present, else .
#   NEEDLE      $NEEDLE, else the literal word "needle" (the marker
#               bench/gen_corpus.sh plants in generated corpora)
#
# Output (one "key: value" per line, easy to grep or eyeball):
#   corpus:       the directory that was measured
#   needle:       the literal string that was counted
#   files:        number of regular files under CORPUS_DIR (recursive,
#                 hidden files included, symlinks not followed)
#   total_bytes:  sum of the sizes of those files, in bytes
#   needle_count: total occurrences of NEEDLE, counted with grep -r
#   needle_lines: lines containing NEEDLE at least once, via grep -r
#
# The needle is matched as a fixed string (grep -F), never a regex, and
# binary files are searched as text (grep -a) so the counts cover the
# same set of files that "files" and "total_bytes" describe. In a corpus
# from bench/gen_corpus.sh each needle sits on its own line, so
# needle_count and needle_lines agree there; they differ only when one
# line carries the needle more than once.

set -eu

if [ $# -gt 2 ]; then
    echo "usage: $0 [CORPUS_DIR] [NEEDLE]" >&2
    exit 2
fi

# --- resolve corpus directory: arg > $CORPUS > known locations > . -------
if [ $# -ge 1 ] && [ -n "$1" ]; then
    corpus=$1
elif [ -n "${CORPUS:-}" ]; then
    corpus=$CORPUS
elif [ -d bench/corpus ]; then
    corpus=bench/corpus
elif [ -d corpus ]; then
    corpus=corpus
elif [ -d tests/corpus ]; then
    corpus=tests/corpus
else
    corpus=.
fi

needle=${2:-${NEEDLE:-needle}}

if [ ! -d "$corpus" ]; then
    echo "corpus_stats: corpus directory does not exist: $corpus" >&2
    exit 2
fi

if [ -z "$needle" ]; then
    echo "corpus_stats: needle must not be empty" >&2
    exit 2
fi

# trim: strip the padding wc puts around its count.
trim() {
    printf '%s' "$1" | tr -d '[:space:]'
}

# --- file count and total bytes -------------------------------------------
# find lists every regular file recursively, hidden ones included, and
# does not follow symlinks -- the same set grep -r searches below.
files=$(find "$corpus" -type f | wc -l)
files=$(trim "$files")

# Exact sum of file sizes: stream the files through wc -c. (du would add
# directory entries and block rounding; this counts file bytes only.)
# With no files at all, find runs nothing and wc still reports 0.
total_bytes=$(find "$corpus" -type f -exec cat {} + | wc -c)
total_bytes=$(trim "$total_bytes")

# --- needle counts via grep -r ---------------------------------------------
# grep exits 1 when nothing matches; that is a count of 0, not an error.
# The pipeline's status is wc's, so set -e does not trip on no matches.
# -o prints one line per occurrence, so wc -l counts occurrences;
# without -o, grep prints one line per matching line.
needle_count=$(grep -r -a -F -o -- "$needle" "$corpus" | wc -l || true)
needle_count=$(trim "$needle_count")

needle_lines=$(grep -r -a -F -- "$needle" "$corpus" | wc -l || true)
needle_lines=$(trim "$needle_lines")

echo "corpus: $corpus"
echo "needle: $needle"
echo "files: $files"
echo "total_bytes: $total_bytes"
echo "needle_count: $needle_count"
echo "needle_lines: $needle_lines"
