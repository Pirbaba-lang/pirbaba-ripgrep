#!/usr/bin/env bash
# Step 5 wired diff cases vs rg: unicode (fold/class/column/byte-offset),
# streaming (stdin, chunk-spanning lines, CRLF, no-trailing-newline),
# types (registry: -t/-T/--type-add/--files), and flag surface
# (--sort/--threads/--crlf/--multiline/--vimgrep/--null/--quiet/...).
#
# Usage: PRG=./path/to/pirbaba-ripgrep bash scripts/wired_rg_diff.sh
# Optional: RG=rg (default), CORPUS=tests/corpus (default),
#           CORPUS3=tests/corpus3 (default, typed files for -t/-T).
# Prints the pass count; exits non-zero if any case fails (2 on
# usage error or preflight failure). Run from the repo root, or
# point CORPUS/CORPUS3/PRG at absolute paths.
# Pattern: scripts/step4_rg_diff_cases.sh.
#
# Oracle hygiene (same as scripts/rg_diff.sh): rg additionally
# gets --no-config --color=never --no-heading, and
# RIPGREP_CONFIG_PATH is unset for both sides -- pirbaba-ripgrep
# reads it too, so a caller's config file must not change what
# either side measures.

set -u
set -f # type-add globs (*.txt) must not expand against the cwd

unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=./pirbaba-ripgrep bash scripts/wired_rg_diff.sh"
        echo "env: PRG RG CORPUS CORPUS3 (see header)"
        exit 0
        ;;
    '') ;;
    *)
        echo "wired_rg_diff: unknown argument: $1" >&2
        echo "usage: PRG=./pirbaba-ripgrep bash scripts/wired_rg_diff.sh" >&2
        exit 2
        ;;
esac

PRG="${PRG:-./pirbaba-ripgrep}"
RG="${RG:-rg}"
CORPUS="${CORPUS:-tests/corpus}"
CORPUS3="${CORPUS3:-tests/corpus3}"

# Preflight: without this, two missing binaries (or a missing
# corpus) both exit non-zero with empty stdout and every case
# "passes" on equal failure. A diff harness must refuse to run
# when there is nothing to diff.
runnable() {
    case "$1" in
        # -f as well as -x: a directory is "executable" too.
        */*) [ -f "$1" ] && [ -x "$1" ] ;;
        *)   command -v "$1" >/dev/null 2>&1 ;;
    esac
}
for _bin in "$PRG" "$RG"; do
    if ! runnable "$_bin"; then
        echo "wired_rg_diff: binary not found or not executable: $_bin" >&2
        exit 2
    fi
done
for _path in "$CORPUS" "$CORPUS3"; do
    if [ ! -d "$_path" ]; then
        echo "wired_rg_diff: corpus dir missing: $_path (run from repo root)" >&2
        exit 2
    fi
done
# -s, not just -e: an emptied corpus file would make both sides
# agree on "no match" and pass every case that reads it.
for _path in "$CORPUS/unicode.txt" "$CORPUS/streaming.txt" \
             "$CORPUS/crlf.txt" "$CORPUS/many.txt" \
             "$CORPUS/hello.txt" "$CORPUS/big_lines.txt"; do
    if [ ! -s "$_path" ]; then
        echo "wired_rg_diff: corpus file missing/empty: $_path (run from repo root)" >&2
        exit 2
    fi
done

UNICODE="$CORPUS/unicode.txt"
STREAMING="$CORPUS/streaming.txt"
CRLF="$CORPUS/crlf.txt"
MANY="$CORPUS/many.txt"
HELLO="$CORPUS/hello.txt"
BIG_LINES="$CORPUS/big_lines.txt"

count=0
pass=0
fail=0

tmp="$(mktemp -d)" || { echo "wired_rg_diff: mktemp failed" >&2; exit 2; }
# Absolute tmp: a relative TMPDIR must not make the trap rm a
# path relative to a different cwd than the one that created it.
tmp="$(CDPATH= cd -- "$tmp" && pwd)" || exit 2
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

record() { # record <0=pass|1=fail> <name>
    count=$((count + 1))
    if [ "$1" -eq 0 ]; then
        pass=$((pass + 1))
        printf 'ok %d - %s\n' "$count" "$2"
    else
        fail=$((fail + 1))
        printf 'not ok %d - %s\n' "$count" "$2"
    fi
}

# Compare the two captured runs: exit codes equal, stdout equal
# after CR normalisation, stderr empty on both sides. Every case
# here expects match (0) or no-match (1); an error exit (>1) on
# either side fails even if both sides error identically -- equal
# failure is not a pass. Trailing CR stripped both sides: known
# accepted presentation difference (rg echoes \r, pirbaba-ripgrep
# prints LF only), same normalisation as scripts/rg_diff.sh and
# scripts/step4_rg_diff_cases.sh. Sorted by default (traversal order
# is not part of the contract); ordered keeps stream order, which
# IS part of the contract for stdin and for --sort.
compare() { # compare <name> <sorted|ordered> <prc> <rrc>
    if [ "$2" = ordered ]; then
        sed 's/\r$//' "$tmp/prg.out" >"$tmp/prg.norm"
        sed 's/\r$//' "$tmp/rg.out" >"$tmp/rg.norm"
    else
        sed 's/\r$//' "$tmp/prg.out" | LC_ALL=C sort >"$tmp/prg.norm"
        sed 's/\r$//' "$tmp/rg.out" | LC_ALL=C sort >"$tmp/rg.norm"
    fi
    if [ "$3" -le 1 ] && [ "$3" -eq "$4" ] &&
        [ ! -s "$tmp/prg.err" ] && [ ! -s "$tmp/rg.err" ] &&
        cmp -s "$tmp/prg.norm" "$tmp/rg.norm"; then
        record 0 "$1"
    else
        record 1 "$1 (exit prg=$3 rg=$4)"
        # Byte-capped: streaming/unicode diff lines are kilobytes.
        # -a: --null output contains NULs; without it diff just
        # says "binary files differ" and shows nothing.
        diff -au "$tmp/rg.norm" "$tmp/prg.norm" 2>/dev/null | head -c 8192 >&2
        if [ -s "$tmp/prg.err" ]; then
            echo "--- prg stderr ---" >&2
            head -c 4096 "$tmp/prg.err" >&2
        fi
        if [ -s "$tmp/rg.err" ]; then
            echo "--- rg stderr ---" >&2
            head -c 4096 "$tmp/rg.err" >&2
        fi
    fi
}

# Exact stdout diff plus exit-code diff, PRG vs rg on identical
# arguments (rg additionally gets the oracle-hygiene flags from
# the header), stdin closed. Sorted unless run_diff_ordered.
run_diff() { # run_diff <name> <args...>
    name="$1"
    shift
    "$PRG" "$@" >"$tmp/prg.out" 2>"$tmp/prg.err" </dev/null
    prc=$?
    "$RG" --no-config --color=never --no-heading "$@" \
        >"$tmp/rg.out" 2>"$tmp/rg.err" </dev/null
    rrc=$?
    compare "$name" sorted "$prc" "$rrc"
}

# Ordered variant: for cases where output order is the behaviour
# under test (--sort), sorting both sides first would mask it.
run_diff_ordered() { # run_diff_ordered <name> <args...>
    name="$1"
    shift
    "$PRG" "$@" >"$tmp/prg.out" 2>"$tmp/prg.err" </dev/null
    prc=$?
    "$RG" --no-config --color=never --no-heading "$@" \
        >"$tmp/rg.out" 2>"$tmp/rg.err" </dev/null
    rrc=$?
    compare "$name" ordered "$prc" "$rrc"
}

# Same, but both sides stream the identical stdin fixture. Output
# order is compared unsorted: a streaming search must emit matches
# in input order, not buffer-and-reorder them.
run_diff_stdin() { # run_diff_stdin <name> <input-file> <args...>
    name="$1"
    input="$2"
    shift 2
    "$PRG" "$@" >"$tmp/prg.out" 2>"$tmp/prg.err" <"$input"
    prc=$?
    "$RG" --no-config --color=never --no-heading "$@" \
        >"$tmp/rg.out" 2>"$tmp/rg.err" <"$input"
    rrc=$?
    compare "$name" ordered "$prc" "$rrc"
}

# --- streaming fixtures (generated, not committed) -------------------------
# Many lines: needle on first, last, and every 10000th line, so a
# chunked reader must carry line state across many refills.
awk 'BEGIN { for (i = 1; i <= 60000; i++)
    printf "line %d%s\n", i, ((i % 10000 == 0 || i == 1) ? " needle" : "") }' \
    >"$tmp/stream_many.txt"
# One line far longer than any read chunk, needle buried mid-line and
# again near the end: the match spans buffer refills. printf loop,
# not string concatenation: s = s "x" 200000 times is O(n^2) in awk
# and cost seconds per run for identical bytes.
awk 'BEGIN { for (i = 0; i < 200000; i++) printf "x";
    printf " needle ";
    for (i = 0; i < 200000; i++) printf "x";
    print " needle end" }' >"$tmp/stream_longline.txt"
printf 'needle one\r\nplain\r\nneedle two\r\n' >"$tmp/stream_crlf.txt"
printf 'plain\nneedle at eof, no newline' >"$tmp/stream_nonl.txt"
printf 'nee\ndle split across lines\nneedle whole\n' >"$tmp/stream_split.txt"
printf 'বাংলা needle বাংলা\n🔥 needle 🔥\nকোনো মিল নেই\n' \
    >"$tmp/stream_unicode.txt"
: >"$tmp/stream_empty.txt"

# Generated fixtures must exist and be non-empty (except the
# deliberately empty one): both sides agreeing on an empty stdin
# would otherwise pass the streaming cases vacuously.
for _f in stream_many.txt stream_longline.txt stream_crlf.txt \
          stream_nonl.txt stream_split.txt stream_unicode.txt; do
    if [ ! -s "$tmp/$_f" ]; then
        echo "wired_rg_diff: fixture generation failed: $_f" >&2
        exit 2
    fi
done

# --- unicode ---------------------------------------------------------------
run_diff "unicode: Bangla literal" --with-filename 'বাংলা' "$UNICODE"
run_diff "unicode: emoji literal" --with-filename '🔥' "$UNICODE"
run_diff "unicode: fixed Bangla phrase" -F --with-filename \
    'বাংলা needle' "$UNICODE"
run_diff "unicode: case fold accented" -i --with-filename 'CAFÉ' "$UNICODE"
run_diff "unicode: case fold enye" -i --with-filename 'ñOÑO' "$UNICODE"
run_diff "unicode: word boundary" -w --with-filename needle "$UNICODE"
run_diff "unicode: column" --column -n --with-filename needle "$UNICODE"
run_diff "unicode: byte offset" -b -n --with-filename needle "$UNICODE"
run_diff "unicode: only-matching" -o --with-filename 'needle' "$UNICODE"
run_diff "unicode: count-matches" --count-matches --with-filename \
    needle "$UNICODE"

# --- streaming -------------------------------------------------------------
run_diff_stdin "stream: stdin basic" "$tmp/stream_unicode.txt" needle
run_diff_stdin "stream: stdin line numbers" "$tmp/stream_unicode.txt" \
    -n needle
run_diff_stdin "stream: stdin count" "$tmp/stream_many.txt" -c needle
run_diff_stdin "stream: stdin many lines, in order" \
    "$tmp/stream_many.txt" -n needle
# --count-matches (2), not -c (1 line): proves the second match,
# past the second 200 KB run, is found too.
run_diff_stdin "stream: stdin long line spans chunks" \
    "$tmp/stream_longline.txt" --count-matches needle
run_diff_stdin "stream: stdin CRLF (CR normalised)" \
    "$tmp/stream_crlf.txt" needle
run_diff_stdin "stream: stdin no trailing newline" \
    "$tmp/stream_nonl.txt" needle
run_diff_stdin "stream: stdin split needle must not join" \
    "$tmp/stream_split.txt" needle
run_diff_stdin "stream: stdin empty, exit 1" "$tmp/stream_empty.txt" needle
run_diff "stream: file chunk-spanning lines" --with-filename \
    needle "$STREAMING"
run_diff "stream: file big lines count" -c --with-filename \
    needle "$BIG_LINES"

# --- types -----------------------------------------------------------------
run_diff "types: -t rust" -t rust needle "$CORPUS3"
run_diff "types: -t rust line numbers" -t rust -n needle "$CORPUS3"
run_diff "types: -T rust" -T rust needle "$CORPUS3"
run_diff "types: --type-not rust" --type-not rust needle "$CORPUS3"
run_diff "types: -t py -t json" -t py -t json needle "$CORPUS3"
run_diff "types: --type-add then -t" --type-add 'mine:*.txt' \
    -t mine needle "$CORPUS3"
run_diff "types: --files -t rust" --files -t rust "$CORPUS3"
run_diff "types: --files -T rust" --files -T rust "$CORPUS3"

# --- flags -----------------------------------------------------------------
run_diff_ordered "flags: --sort path" --sort path needle "$CORPUS"
run_diff "flags: --threads 1" --threads 1 needle "$CORPUS"
run_diff "flags: --threads=1 equals form" --threads=1 needle "$CORPUS"
# 'line$' only matches under --crlf (the \r is line terminator,
# not content): plain 'needle' would pass even if --crlf were
# parsed and ignored.
run_diff "flags: --crlf" --crlf --with-filename 'line$' "$CRLF"
run_diff "flags: --multiline across lines" --multiline \
    --with-filename 'nee\ndle' "$STREAMING"
run_diff "flags: --vimgrep" --vimgrep needle "$MANY"
# Both files match: with one match there is no separator between
# entries to verify, only a trailing NUL. --threads 1 pins entry
# order (parallel explicit-file order is racy, and the NUL-joined
# output is one "line" that sort cannot reorder); arg order here
# is also sorted order, so a path-sorting prg agrees.
run_diff "flags: --null files-with-matches" --threads 1 --null -l \
    needle "$MANY" "$STREAMING"
run_diff "flags: --files-without-match" --files-without-match \
    needle "$HELLO" "$MANY"
run_diff "flags: --include-zero count no match" --include-zero \
    -c zzzqqqnomatch --with-filename "$HELLO"
run_diff "flags: --quiet match (exit only)" --quiet needle "$MANY"
run_diff "flags: --quiet no match (exit only)" --quiet \
    zzzqqqnomatch "$MANY"
run_diff "flags: --max-count=2" --max-count=2 --with-filename \
    needle "$MANY"

printf 'wired_rg_diff: %d/%d passed (%d failed)\n' \
    "$pass" "$count" "$fail"
[ "$fail" -eq 0 ]
