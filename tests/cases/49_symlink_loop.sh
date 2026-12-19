#!/bin/sh
# Case 49: --follow with a directory symlink loop.
# Env: PRG = path to pirbaba-ripgrep binary. Run from repo root.
# A directory symlink that points back to itself / an ancestor must
# not make the walk loop forever (or report the same file over and
# over): the search terminates promptly, reports the real file
# exactly once, and exits 0 (loop silently skipped) or 2 (loop
# reported as an error on stderr). A hang is a failure, enforced by
# a timeout guard around the search.
# Output format: path:text without -n.
# Exit codes: 0 = match, 1 = no match, 2 = error.

CASE="49_symlink_loop"
PRG=${PRG:-./pirbaba-ripgrep}

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM

# Fixture: one real matching file, a self-referential directory
# symlink (root/self -> root), and an ancestor loop one level down
# (root/sub/up -> root). Following either naively recurses forever.
mkdir -p "$tmp/root/sub" || exit 1
printf 'needle in the loop root\n' > "$tmp/root/file.txt" || exit 1
ln -s . "$tmp/root/self" || exit 1
ln -s .. "$tmp/root/sub/up" || exit 1

# Exact expected stdout: the one real file, exactly once. Any
# repeated reporting through the loop links differs and fails.
printf '%s\n' "$tmp/root/file.txt:needle in the loop root" > "$tmp/expected"

# Run with a timeout guard so a looping walk fails this case
# instead of hanging the whole suite.
timed_out=0
if command -v timeout >/dev/null 2>&1; then
    timeout 10 "$PRG" --follow needle "$tmp/root" \
        > "$tmp/actual" 2> "$tmp/stderr" < /dev/null
    code=$?
    if [ "$code" -eq 124 ]; then
        timed_out=1
    fi
else
    # POSIX fallback watchdog: kill the search after 10 seconds.
    "$PRG" --follow needle "$tmp/root" \
        > "$tmp/actual" 2> "$tmp/stderr" < /dev/null &
    pid=$!
    ( sleep 10
      : > "$tmp/timed_out"
      kill -9 "$pid" 2>/dev/null ) >/dev/null 2>&1 &
    watchdog=$!
    wait "$pid"
    code=$?
    kill "$watchdog" 2>/dev/null
    wait "$watchdog" 2>/dev/null
    if [ -e "$tmp/timed_out" ]; then
        timed_out=1
    fi
fi

if [ "$timed_out" -ne 0 ]; then
    echo "FAIL $CASE: --follow did not terminate within 10s (symlink loop hang)"
    exit 1
fi

# Terminating is not enough: exit must be 0 (match, loop skipped)
# or 2 (match with loop error reported). 1 (no match) or anything
# else is wrong, since the real file does contain the pattern.
case "$code" in
    0|2) ;;
    *)
        echo "FAIL $CASE: exit $code, want 0 or 2"
        echo "--- stdout ---"
        cat "$tmp/actual"
        echo "--- stderr ---"
        cat "$tmp/stderr"
        exit 1
        ;;
esac

if ! cmp -s "$tmp/expected" "$tmp/actual"; then
    echo "FAIL $CASE: stdout differs (exit $code)"
    echo "--- expected ---"
    cat "$tmp/expected"
    echo "--- actual ---"
    cat "$tmp/actual"
    echo "--- stderr ---"
    cat "$tmp/stderr"
    exit 1
fi

echo "PASS $CASE"
exit 0
