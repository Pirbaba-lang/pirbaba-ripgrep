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
# Step 7 defect cases (second fixture, defect.txt, below):
# absolute -b offsets past the first 1MiB chunk, -q silence +
# early exit, -l/-m caps, and --stats matches/matched-lines
# counts on the streaming path. Read-error-as-EOF has no
# honest CI trigger (see the limit note at the end), so it is
# documented there instead of faked.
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

# --- Step 7 streaming defects ---------------------------------------
# defect.txt: 270000 lines x 64 bytes = 17280000 bytes (>16MiB,
# so plain modes take search_stream_fd). Needle lines:
#   line     1  starts      0  "streamneedle head"      1 occurrence
#   line 16385  starts 1048576 "xx streamneedle tail"   1 occurrence
#               (= 1MiB exactly: first byte of the 2nd 1MiB chunk,
#               needle itself at 1048579)
#   line 200000 starts 12799936 "streamneedle streamneedle"
#                                                        2 occurrences
#   line 270000 starts 17279936 "tail streamneedle"      1 occurrence
# Totals: 4 matched lines, 5 occurrences. -b prints the line's
# absolute start offset (plain mode, no -o), so the expected
# offsets are 0 / 1048576 / 12799936 / 17279936; a buffer-relative
# offset (the Step 7 defect) fails cases 10-11. Expected files
# are emitted by the same awk with the offsets/line numbers as
# hand-computed literals; case 8 re-checks the needle positions
# against grep -b -o so a generator slip cannot pass silently.
awk '
    function pad(s) { while (length(s) < 63) s = s "x"; return s }
    BEGIN {
        l1 = pad("streamneedle head")
        l2 = pad("xx streamneedle tail")
        l3 = pad("streamneedle streamneedle")
        l4 = pad("tail streamneedle")
        filler = pad("")
        for (i = 1; i <= 270000; i++) {
            if (i == 1) print l1
            else if (i == 16385) print l2
            else if (i == 200000) print l3
            else if (i == 270000) print l4
            else print filler
        }
        print "defect.txt:1:" l1 > "exp_n.txt"
        print "defect.txt:16385:" l2 > "exp_n.txt"
        print "defect.txt:200000:" l3 > "exp_n.txt"
        print "defect.txt:270000:" l4 > "exp_n.txt"
        print "defect.txt:1:0:" l1 > "exp_nb.txt"
        print "defect.txt:16385:1048576:" l2 > "exp_nb.txt"
        print "defect.txt:200000:12799936:" l3 > "exp_nb.txt"
        print "defect.txt:270000:17279936:" l4 > "exp_nb.txt"
        print "defect.txt:0:" l1 > "exp_b.txt"
        print "defect.txt:1048576:" l2 > "exp_b.txt"
        print "defect.txt:12799936:" l3 > "exp_b.txt"
        print "defect.txt:17279936:" l4 > "exp_b.txt"
        print "defect.txt:" l1 > "exp_plain.txt"
        print "defect.txt:" l2 > "exp_plain.txt"
        print "defect.txt:" l3 > "exp_plain.txt"
        print "defect.txt:" l4 > "exp_plain.txt"
        print "defect.txt:" l1 > "exp_m1.txt"
        print "defect.txt:" l1 > "exp_m2.txt"
        print "defect.txt:" l2 > "exp_m2.txt"
    }
' >defect.txt || { echo "FAIL verify_streaming: defect fixture generation" >&2; echo "verify_streaming: PASS $pass FAIL $((fail + 1))"; exit 1; }

# 7. Defect fixture is exactly the planned size, over the gate.
bytes=$(wc -c <defect.txt | tr -d '[:space:]')
if [ "$bytes" -eq 17280000 ] && [ "$bytes" -gt 16777216 ]; then
    ok "defect fixture size $bytes bytes (>16MiB)"
else
    bad "defect fixture size" "got $bytes, want 17280000"
fi

# 8. Needles really sit at the planned absolute offsets.
LC_ALL=C grep -a -b -o 'streamneedle' defect.txt >doff.out 2>doff.err; grc=$?
printf '%s\n' '0:streamneedle' '1048579:streamneedle' '12799936:streamneedle' \
    '12799949:streamneedle' '17279941:streamneedle' >doff.exp
if [ "$grc" -eq 0 ] && cmp -s doff.exp doff.out; then
    ok "defect fixture needle offsets (1MiB boundary + tail)"
else
    bad "defect fixture needle offsets" "grep exit $grc"
    diff -au doff.exp doff.out 2>/dev/null | head -c 2048 >&2
fi

# 9. -n line numbers exact past chunk boundaries, = grep -H -n.
LC_ALL=C grep -H -n 'streamneedle' defect.txt >dgrep.out 2>dgrep.err; grc=$?
"$PRG" -H -n 'streamneedle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ "$grc" -eq 0 ] && [ ! -s dprg.err ] \
    && cmp -s exp_n.txt dprg.out && cmp -s dgrep.out dprg.out; then
    ok "PRG -n line numbers 1/16385/200000/270000"
else
    bad "PRG -n line numbers" "exit prg=$prc grep=$grc"
    diff -au exp_n.txt dprg.out 2>/dev/null | head -c 2048 >&2
fi

# 10. Defect 1: -n -b byte offsets are absolute, not chunk-relative.
"$PRG" -H -n -b 'streamneedle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s dprg.err ] && cmp -s exp_nb.txt dprg.out; then
    ok "PRG -n -b absolute offsets 0/1048576/12799936/17279936"
else
    bad "PRG -n -b absolute offsets" "exit $prc"
    diff -au exp_nb.txt dprg.out 2>/dev/null | head -c 2048 >&2
fi

# 11. Defect 1, -b alone (no -n): same absolute offsets.
"$PRG" -H -b 'streamneedle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s dprg.err ] && cmp -s exp_b.txt dprg.out; then
    ok "PRG -b absolute offsets past first chunk"
else
    bad "PRG -b absolute offsets" "exit $prc"
    diff -au exp_b.txt dprg.out 2>/dev/null | head -c 2048 >&2
fi

# 12. -c counts matched lines on the streaming path.
"$PRG" -H -c 'streamneedle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
printf 'defect.txt:4\n' >exp_c.txt
if [ "$prc" -eq 0 ] && [ ! -s dprg.err ] && cmp -s exp_c.txt dprg.out; then
    ok "PRG -c count 4 on streaming path"
else
    bad "PRG -c count" "exit $prc, got '$(cat dprg.out)'"
fi

# 13. -l lists the file once, exit 0.
"$PRG" -l 'streamneedle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
printf 'defect.txt\n' >exp_l.txt
if [ "$prc" -eq 0 ] && [ ! -s dprg.err ] && cmp -s exp_l.txt dprg.out; then
    ok "PRG -l lists streaming file once"
else
    bad "PRG -l" "exit $prc, got '$(cat dprg.out)'"
fi

# 14. -l no-match: exit 1, no output.
"$PRG" -l 'zzz_no_such_needle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
if [ "$prc" -eq 1 ] && [ ! -s dprg.out ] && [ ! -s dprg.err ]; then
    ok "PRG -l no-match exits 1"
else
    bad "PRG -l no-match exits 1" "exit $prc"
fi

# 15. -m 1 prints exactly the first matched line.
"$PRG" -H -m 1 'streamneedle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s dprg.err ] && [ "$(lines dprg.out)" -eq 1 ] \
    && cmp -s exp_m1.txt dprg.out; then
    ok "PRG -m 1 prints 1 line"
else
    bad "PRG -m 1" "exit $prc, lines $(lines dprg.out)"
fi

# 16. -m 2 caps across the 1MiB chunk boundary (lines 1 + 16385).
"$PRG" -H -m 2 'streamneedle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s dprg.err ] && [ "$(lines dprg.out)" -eq 2 ] \
    && cmp -s exp_m2.txt dprg.out; then
    ok "PRG -m 2 prints lines 1 and 16385 only"
else
    bad "PRG -m 2" "exit $prc, lines $(lines dprg.out)"
    diff -au exp_m2.txt dprg.out 2>/dev/null | head -c 2048 >&2
fi

# 17. Defect 2: -q on a streaming match is silent, exit 0.
"$PRG" -q 'streamneedle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s dprg.out ] && [ ! -s dprg.err ]; then
    ok "PRG -q streaming match silent exit 0"
else
    bad "PRG -q streaming match" "exit $prc, stdout $(wc -c <dprg.out | tr -d '[:space:]') bytes"
fi

# 18. -q no-match scans everything, exit 1, silent.
"$PRG" -q 'zzz_no_such_needle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
if [ "$prc" -eq 1 ] && [ ! -s dprg.out ] && [ ! -s dprg.err ]; then
    ok "PRG -q no-match exits 1 silent"
else
    bad "PRG -q no-match exits 1" "exit $prc"
fi

# 19. Defect 2, early exit: match is on line 1 of defect.txt and
#     the next path does not exist. Stopping at the match means
#     the missing path is never touched: exit 0, no error. A
#     scan-on implementation reports the missing path (exit 2).
"$PRG" -q 'streamneedle' defect.txt nope_xyz.txt >dprg.out 2>dprg.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s dprg.out ] && [ ! -s dprg.err ]; then
    ok "PRG -q stops before missing next path"
else
    bad "PRG -q stops before missing next path" "exit $prc"
    [ -s dprg.err ] && head -c 512 dprg.err >&2
fi

# 20. Defect 2, early exit under timeout: same shape with a FIFO
#     as the next path; opening it would block, so returning at
#     all proves -q stopped (124 = blocked). Cases 19-20 prove
#     exit before the next path is opened; they do NOT prove
#     the scan stopped mid-file -- suppress-output + scan to
#     EOF + stop between files would also pass. No honest
#     non-timing CI test separates those (a FIFO cannot be the
#     >=16MiB file itself: its stat size is 0, under the gate),
#     and a wall-clock assert on a bigger file would be flaky.
#     Likewise -l/-m are per-file caps: rg proceeds to the next
#     file, so no FIFO/missing-path trick applies, and cases
#     13-16 assert only output/exit, not intra-file early exit.
if command -v mkfifo >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1; then
    mkfifo zfifo
    timeout 5 "$PRG" -q 'streamneedle' defect.txt zfifo >dprg.out 2>dprg.err </dev/null; prc=$?
    rm -f zfifo
    if [ "$prc" -eq 0 ] && [ ! -s dprg.out ] && [ ! -s dprg.err ]; then
        ok "PRG -q early exit before FIFO (timeout-guarded)"
    else
        bad "PRG -q early exit before FIFO" "exit $prc (124 = blocked on FIFO)"
    fi
else
    echo "skip PRG -q early exit FIFO (mkfifo/timeout unavailable)"
fi

# 21. Defect 3: --stats counts occurrences (5) and matched
#     lines (4) on the streaming path, byte-exact block.
cat exp_plain.txt >exp_stats.txt
printf '5 matches\n4 matched lines\n1 files searched\n17280000 bytes searched\n' >>exp_stats.txt
"$PRG" --stats -H 'streamneedle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s dprg.err ] && cmp -s exp_stats.txt dprg.out; then
    ok "PRG --stats 5 matches / 4 matched lines streaming"
else
    bad "PRG --stats streaming counts" "exit $prc"
    diff -au exp_stats.txt dprg.out 2>/dev/null | head -c 2048 >&2
fi

# 22. --stats no-match: full scan totals, exit 1.
printf '0 matches\n0 matched lines\n1 files searched\n17280000 bytes searched\n' >exp_stats_no.txt
"$PRG" --stats -H 'zzz_no_such_needle' defect.txt >dprg.out 2>dprg.err </dev/null; prc=$?
if [ "$prc" -eq 1 ] && [ ! -s dprg.err ] && cmp -s exp_stats_no.txt dprg.out; then
    ok "PRG --stats no-match 0/0/1/17280000 exit 1"
else
    bad "PRG --stats no-match" "exit $prc"
    diff -au exp_stats_no.txt dprg.out 2>/dev/null | head -c 2048 >&2
fi

# Defect 4 (read error treated as EOF) is NOT covered here, on
# purpose: there is no honest CI trigger for a mid-stream read
# error. An explicit directory is recursed, never opened as a
# file (verify_exitcodes empty_dir), so it never reaches
# search_stream_fd; chmod 000 fails at open ("cannot open",
# exit 2) before streaming starts and is ignored under root;
# a FIFO/special file stats under the 16MiB gate. What remains
# is truncating the file mid-read -- a race, not a test. This
# script therefore proves nothing about defect 4; it needs a
# unit-level fault injection or a manual check, not a fake case.

echo "verify_streaming: PASS $pass FAIL $fail"
if [ "$fail" -eq 0 ]; then
    echo "STREAMING OK $pass/$((pass + fail))"
else
    echo "STREAMING FAIL $pass/$((pass + fail))"
fi
[ "$fail" -eq 0 ]
