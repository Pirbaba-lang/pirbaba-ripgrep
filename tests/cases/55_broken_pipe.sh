#!/bin/sh
# 55_broken_pipe: many matches piped to `head -n 1` must terminate
# promptly once head closes the pipe: no hang, no crash.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
#
# Acceptable PRG exits: 0 (broken pipe handled gracefully) or 141
# (128+13, killed by SIGPIPE -- the traditional Unix filter death).
# Anything else fails: 124 means `timeout` had to kill a hung PRG,
# and e.g. 101 (panic) or 139 (SIGSEGV) means it crashed on EPIPE.
#
# A plain `"$PRG" ... | head -n 1` pipeline cannot assert this: POSIX
# sh reports only head's exit status, so a hung-then-killed or crashed
# PRG would be invisible. A FIFO with head in the background is the
# same pipe, but lets the script capture PRG's own status too.

CASE=55_broken_pipe
PRG=${PRG:-./pirbaba-ripgrep}
fail=0

tmp=$(mktemp -d) || { echo "FAIL $CASE: cannot create temp dir"; exit 1; }
trap 'rm -rf "$tmp"' EXIT INT TERM

# Far more output than any pipe buffer holds (100000 lines, several MB),
# so PRG cannot finish writing before head exits; it must hit the
# closed pipe partway through.
awk 'BEGIN {
    for (i = 1; i <= 100000; i++)
        printf "needle %06d xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\n", i
}' >"$tmp/many.txt" || { echo "FAIL $CASE: cannot generate fixture"; exit 1; }

mkfifo "$tmp/fifo" || { echo "FAIL $CASE: cannot create fifo"; exit 1; }

# head first (it blocks opening the fifo for reading until PRG opens
# it for writing), then PRG in the foreground so its status is ours.
head -n 1 <"$tmp/fifo" >"$tmp/got" 2>"$tmp/head.err" &
head_pid=$!

if command -v timeout >/dev/null 2>&1; then
    timeout 10 "$PRG" needle "$tmp/many.txt" >"$tmp/fifo" 2>"$tmp/err"
else
    "$PRG" needle "$tmp/many.txt" >"$tmp/fifo" 2>"$tmp/err"
fi
prg_code=$?

wait "$head_pid"
head_code=$?

case $prg_code in
    0|141) ;;
    *)
        fail=1
        echo "FAIL $CASE: PRG exit $prg_code, want 0 (graceful) or 141 (SIGPIPE)"
        echo "  --- PRG stderr ---"
        cat "$tmp/err"
        echo "  --- end ---"
        ;;
esac

if [ "$head_code" -ne 0 ]; then
    fail=1
    echo "FAIL $CASE: head exit $head_code, want 0"
    cat "$tmp/head.err"
fi

# Exactly one line out of head, and it is the first match.
printf '%s:needle 000001 xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\n' \
    "$tmp/many.txt" >"$tmp/want"
if ! cmp -s "$tmp/want" "$tmp/got"; then
    fail=1
    echo "FAIL $CASE: head output is not exactly the first matching line"
    echo "  --- expected ---"
    cat "$tmp/want"
    echo "  --- actual ---"
    cat "$tmp/got"
    echo "  --- end ---"
fi

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
fi
echo "FAIL $CASE"
exit 1
