#!/usr/bin/env bash
# verify_streaming.sh -- Step 6 streaming verification for the
# >=16MiB file path (src/main.prr: fsize >= 16777216 routes to
# search_stream_fd, which reads 1MiB chunks and carries the partial
# line across reads). Generates one >16MiB file in a tmp dir with
# the needle placed at exact byte offsets around chunk boundaries,
# then compares $PRG output byte-for-byte against grep -n.
#
# Needle "streamneedle" (12 bytes) starts at:
#        0  first line, offset 0
#    65533  straddles 64KiB   (3 bytes before, 9 after)
#  1048564  ends exactly at 1MiB; its LF is the next chunk's 1st byte
#  2097152  starts exactly at 2MiB (first byte of a 1MiB chunk)
#  3145727  straddles 3MiB    (1 before, 11 after)
#  4194299  straddles 4MiB    (5 before, 7 after)
#  5242869  straddles 5MiB    (11 before, 1 after)
# 16777210  straddles 16MiB   (6 before, 6 after)
# 17825797  final line at EOF, no trailing LF
# File size is exactly 17825809 bytes (> 16MiB, past a 17th chunk);
# filler is 64-byte lines of 'x', so no filler line can match.
# Fixture placement is itself verified with grep -b -o offsets.
#
# Usage: PRG=./pirbaba-ripgrep bash scripts/verify_streaming.sh
# Env: PRG (default ./pirbaba-ripgrep); a positional arg overrides it.
# Missing/non-executable PRG is a FAIL. Prints PASS/FAIL counts;
# exit non-zero on any failure. Oracle hygiene: RIPGREP_CONFIG_PATH
# is unset, grep runs under LC_ALL=C, and both sides get -H because
# PRG prints the filename even for a single explicit file.

set -u
unset RIPGREP_CONFIG_PATH

PRG="${1:-${PRG:-./pirbaba-ripgrep}}"
pass=0 fail=0

runnable() { case "$1" in */*) [ -f "$1" ] && [ -x "$1" ] ;; *) command -v "$1" >/dev/null 2>&1 ;; esac; }
# Resolve a relative PRG against the caller's cwd before cd'ing away.
case "$PRG" in */*) case "$PRG" in /*) ;; *) PRG="$PWD/${PRG#./}" ;; esac ;; esac

if ! runnable "$PRG"; then
    echo "FAIL verify_streaming: PRG not executable: $PRG" >&2
    echo "verify_streaming: PASS 0 FAIL 1"
    exit 1
fi
if ! command -v grep >/dev/null 2>&1; then
    echo "FAIL verify_streaming: grep (oracle) not found" >&2
    echo "verify_streaming: PASS 0 FAIL 1"
    exit 1
fi

tmp="$(mktemp -d)" || { echo "verify_streaming: PASS 0 FAIL 1"; exit 1; }
tmp="$(CDPATH= cd -- "$tmp" && pwd)" || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || exit 1

# --- fixture ----------------------------------------------------------------
# awk tracks the byte offset exactly: filler_until(goal) emits 64-byte
# filler lines plus one short line so the next line starts at goal;
# needle_at(target, pad, suffix) then puts pad 'x' bytes and the
# needle on that line, so the needle starts exactly at target.
awk '
    function emit(s) { printf "%s", s; off += length(s) }
    function filler_until(goal,    r, s, i) {
        while (off + 64 <= goal) emit(filler63 "\n")
        if (off < goal) {
            r = goal - off; s = ""
            for (i = 1; i < r; i++) s = s "x"
            emit(s "\n")
        }
    }
    function needle_at(target, pad, suffix,    s, i) {
        filler_until(target - pad)
        s = ""
        for (i = 0; i < pad; i++) s = s "x"
        emit(s needle suffix)
    }
    BEGIN {
        needle = "streamneedle"; off = 0; filler63 = ""
        for (i = 0; i < 63; i++) filler63 = filler63 "x"
        needle_at(0,        0,  " head\n")
        needle_at(65533,    10, " tail\n")
        needle_at(1048564,  10, "\n")
        needle_at(2097152,  0,  " tail\n")
        needle_at(3145727,  10, " tail\n")
        needle_at(4194299,  10, " tail\n")
        needle_at(5242869,  10, " tail\n")
        needle_at(16777210, 10, " tail\n")
        filler_until(17825792)
        emit("tail " needle)
    }
' >stream.txt || { echo "FAIL verify_streaming: fixture generation" >&2; echo "verify_streaming: PASS 0 FAIL 1"; exit 1; }

expected_offsets='0:streamneedle
65533:streamneedle
1048564:streamneedle
2097152:streamneedle
3145727:streamneedle
4194299:streamneedle
5242869:streamneedle
16777210:streamneedle
17825797:streamneedle'
expected_count=9
expected_bytes=17825809

# --- harness ----------------------------------------------------------------
ok()   { pass=$((pass + 1)); printf 'ok %d - %s\n' $((pass + fail)) "$1"; }
bad()  { fail=$((fail + 1)); printf 'not ok %d - %s%s\n' $((pass + fail)) "$1" "${2:+ ($2)}"; }
lines() { wc -l <"$1" | tr -d '[:space:]'; }

# 1. Fixture is exactly the planned size and over the 16MiB gate.
bytes=$(wc -c <stream.txt | tr -d '[:space:]')
if [ "$bytes" -eq "$expected_bytes" ] && [ "$bytes" -gt 16777216 ]; then
    ok "fixture size $bytes bytes (>16MiB)"
else
    bad "fixture size" "got $bytes, want $expected_bytes"
fi

# 2. Needles really sit at the planned byte offsets (oracle self-check,
#    so a generator slip cannot masquerade as a PRG failure or pass).
LC_ALL=C grep -a -b -o 'streamneedle' stream.txt >offsets.out 2>offsets.err; grc=$?
printf '%s\n' "$expected_offsets" >offsets.exp
if [ "$grc" -eq 0 ] && cmp -s offsets.exp offsets.out; then
    ok "fixture needle offsets at chunk boundaries/end"
else
    bad "fixture needle offsets" "grep exit $grc"
    diff -au offsets.exp offsets.out 2>/dev/null | head -c 2048 >&2
fi

# 3. Oracle: grep -H -n finds exactly the expected count.
LC_ALL=C grep -H -n 'streamneedle' stream.txt >grep.out 2>grep.err; grc=$?
if [ "$grc" -eq 0 ] && [ "$(lines grep.out)" -eq "$expected_count" ]; then
    ok "grep -n count $expected_count"
else
    bad "grep -n count" "exit $grc, lines $(lines grep.out)"
fi

# 4. PRG -H -n output is byte-identical to grep -H -n (same line
#    numbers, same line text, same order), exit 0, stderr empty.
"$PRG" -H -n 'streamneedle' stream.txt >prg.out 2>prg.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s prg.err ] && cmp -s grep.out prg.out; then
    ok "PRG -n matches grep -n byte-for-byte"
else
    bad "PRG -n matches grep -n" "exit prg=$prc grep=$grc, lines prg=$(lines prg.out) grep=$(lines grep.out)"
    diff -au grep.out prg.out 2>/dev/null | head -c 4096 >&2
    [ -s prg.err ] && { echo '--- prg stderr ---' >&2; head -c 2048 prg.err >&2; }
fi

# 5. Counts: PRG -H -c equals grep -H -c and the expected count.
LC_ALL=C grep -H -c 'streamneedle' stream.txt >grep_c.out 2>grep_c.err; grc=$?
"$PRG" -H -c 'streamneedle' stream.txt >prg_c.out 2>prg_c.err </dev/null; prc=$?
printf 'stream.txt:%s\n' "$expected_count" >count.exp
if [ "$prc" -eq 0 ] && [ "$grc" -eq 0 ] && [ ! -s prg_c.err ] \
    && cmp -s count.exp prg_c.out && cmp -s grep_c.out prg_c.out; then
    ok "PRG -c count $expected_count matches grep -c"
else
    bad "PRG -c count" "exit prg=$prc grep=$grc, prg='$(cat prg_c.out)', grep='$(cat grep_c.out)'"
fi

# 6. Absent needle: both scan the whole file and exit 1, no output.
LC_ALL=C grep -H -n 'zzz_no_such_needle' stream.txt >grep_no.out 2>grep_no.err; grc=$?
"$PRG" -H -n 'zzz_no_such_needle' stream.txt >prg_no.out 2>prg_no.err </dev/null; prc=$?
if [ "$prc" -eq 1 ] && [ "$grc" -eq 1 ] && [ ! -s prg_no.out ] && [ ! -s prg_no.err ]; then
    ok "PRG no-match exits 1 like grep"
else
    bad "PRG no-match exits 1" "exit prg=$prc grep=$grc"
fi

echo "verify_streaming: PASS $pass FAIL $fail"
[ "$fail" -eq 0 ]
