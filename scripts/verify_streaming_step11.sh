#!/usr/bin/env bash
# verify_streaming_step11.sh -- Step 11 slice D streaming residue
# verification for the >=16MiB file path (src/main.prr:
# stream_plain_ok + search_stream_fd/search_stream_multi_fd +
# stream_dec_* decode layer). Covers the modes wired in Step 11 D:
#   -o/--only-matching (line mode, -n/-b absolute, -B context,
#     and -U -F segment form), --passthru, --stop-on-nonmatch
#     (incl. passthru combination + early-exit stats),
#     multi-pattern -e/-f (line mode; combined regex), UTF-16LE
#     explicit + auto-BOM, UTF-16BE explicit, UTF-8 BOM strip,
#     transcoded CR kept, decoded -o byte offsets.
# Regex -U stays on the mmap fallback by design (unbounded span,
# docs/streaming-mainpath.md); the last case pins its output only.
#
# Fixtures (tmp dir, generated, no python):
#   big.txt    270000 lines x 64B = 17280000B. streamneedle on
#              lines 1, 16385 (beta line, chunk boundary),
#              200000 (x2), 270000; secondneedle on 200001;
#              alpha ends line 16384, beta starts 16385.
#   le_big.txt UTF-16LE+BOM, 140000 decoded lines x 64B
#              (17920002B raw). Needle lines 1 (CRLF, CR kept),
#              100000 (x2), 140000.
#   be_big.txt UTF-16BE no BOM, same decoded shape, needle
#              lines 1, 140000.
#   u8bom_big.txt = UTF-8 BOM + big.txt.
#
# Usage: PRG=./pirbaba-ripgrep bash scripts/verify_streaming_step11.sh
# Env: PRG (default ./pirbaba-ripgrep); a positional arg overrides.
# Missing/non-executable PRG is a FAIL. Prints PASS/FAIL counts;
# exit non-zero on any failure. Oracle hygiene as in
# verify_streaming.sh: RIPGREP_CONFIG_PATH unset, grep LC_ALL=C,
# -H on both sides.
#
# Wired in CI as the Step 11 gate (.github/workflows/ci.yml).

set -u
unset RIPGREP_CONFIG_PATH

PRG="${1:-${PRG:-./pirbaba-ripgrep}}"
pass=0 fail=0

runnable() { case "$1" in */*) [ -f "$1" ] && [ -x "$1" ] ;; *) command -v "$1" >/dev/null 2>&1 ;; esac; }
case "$PRG" in */*) case "$PRG" in /*) ;; *) PRG="$PWD/${PRG#./}" ;; esac ;; esac

if ! runnable "$PRG"; then
    echo "FAIL verify_streaming_step11: PRG not executable: $PRG" >&2
    echo "verify_streaming_step11: PASS 0 FAIL 1"
    exit 1
fi
if ! command -v grep >/dev/null 2>&1; then
    echo "FAIL verify_streaming_step11: grep (oracle) not found" >&2
    echo "verify_streaming_step11: PASS 0 FAIL 1"
    exit 1
fi

tmp="$(mktemp -d)" || { echo "verify_streaming_step11: PASS 0 FAIL 1"; exit 1; }
tmp="$(CDPATH= cd -- "$tmp" && pwd)" || exit 1
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$tmp" || exit 1

ok()   { pass=$((pass + 1)); printf 'ok %d - %s\n' $((pass + fail)) "$1"; }
bad()  { fail=$((fail + 1)); printf 'not ok %d - %s%s\n' $((pass + fail)) "$1" "${2:+ ($2)}"; }
lines() { wc -l <"$1" | tr -d '[:space:]'; }
bytesof() { wc -c <"$1" | tr -d '[:space:]'; }

# --- fixture: big.txt -------------------------------------------------------
awk '
    function pad(s) { while (length(s) < 63) s = s "x"; return s }
    function padend(s,    t) {
        t = ""
        while (length(t) + length(s) < 63) t = t "x"
        return t s
    }
    BEGIN {
        l1 = pad("streamneedle head")
        la = padend("alpha")
        lb = pad("beta streamneedle tail")
        l2 = pad("streamneedle streamneedle")
        ls = pad("secondneedle here")
        lt = pad("tail streamneedle")
        f = pad("")
        for (i = 1; i <= 270000; i++) {
            if (i == 1) line = l1
            else if (i == 16384) line = la
            else if (i == 16385) line = lb
            else if (i == 200000) line = l2
            else if (i == 200001) line = ls
            else if (i == 270000) line = lt
            else line = f
            print line
            matched = (i == 1 || i == 16385 || i == 200000 || i == 270000)
            if (matched) print "big.txt:" i ":" line > "exp_passthru.txt"
            else print "big.txt-" i "-" line > "exp_passthru.txt"
        }
        print "big.txt:" la > "exp_alpha_beta.txt"
        print "big.txt:" lb > "exp_alpha_beta.txt"
    }
' >big.txt || { echo "FAIL verify_streaming_step11: fixture generation" >&2; echo "verify_streaming_step11: PASS 0 FAIL 1"; exit 1; }

printf 'streamneedle\nsecondneedle\n' >pats.txt
printf '\357\273\277' >u8bom_big.txt
cat big.txt >>u8bom_big.txt

# --- fixtures: UTF-16 -------------------------------------------------------
# enc_le/enc_be build the encoded line (incl. LF unit) as an awk
# string; NUL bytes in awk strings are handled by gawk and mawk.
awk '
    function pad(s) { while (length(s) < 63) s = s "x"; return s }
    function pad62(s) { while (length(s) < 62) s = s "x"; return s }
    function enc_le(s,    o, i) {
        o = ""
        for (i = 1; i <= length(s); i++) o = o substr(s, i, 1) "\000"
        return o "\n\000"
    }
    BEGIN {
        printf "\377\376"
        f = enc_le(pad(""))
        l1 = enc_le(pad62("streamneedle head") "\r")
        l2 = enc_le(pad("streamneedle streamneedle"))
        lt = enc_le(pad("tail streamneedle"))
        for (i = 1; i <= 140000; i++) {
            if (i == 1) printf "%s", l1
            else if (i == 100000) printf "%s", l2
            else if (i == 140000) printf "%s", lt
            else printf "%s", f
        }
    }
' >le_big.txt || { echo "FAIL verify_streaming_step11: le fixture" >&2; echo "verify_streaming_step11: PASS $pass FAIL $((fail + 1))"; exit 1; }

awk '
    function pad(s) { while (length(s) < 63) s = s "x"; return s }
    function enc_be(s,    o, i) {
        o = ""
        for (i = 1; i <= length(s); i++) o = o "\000" substr(s, i, 1)
        return o "\000\n"
    }
    BEGIN {
        f = enc_be(pad(""))
        l1 = enc_be(pad("streamneedle head"))
        lt = enc_be(pad("tail streamneedle"))
        for (i = 1; i <= 140000; i++) {
            if (i == 1) printf "%s", l1
            else if (i == 140000) printf "%s", lt
            else printf "%s", f
        }
    }
' >be_big.txt || { echo "FAIL verify_streaming_step11: be fixture" >&2; echo "verify_streaming_step11: PASS $pass FAIL $((fail + 1))"; exit 1; }

# 1. Fixtures over the 16MiB gate, exact sizes.
if [ "$(bytesof big.txt)" -eq 17280000 ] && [ "$(bytesof le_big.txt)" -eq 17920002 ] \
    && [ "$(bytesof be_big.txt)" -eq 17920000 ]; then
    ok "fixtures over gate (big 17280000, le 17920002, be 17920000)"
else
    bad "fixture sizes" "big=$(bytesof big.txt) le=$(bytesof le_big.txt) be=$(bytesof be_big.txt)"
fi

# --- -o line mode ------------------------------------------------------------
# 2. -o -H -n = grep -H -n -o (5 occurrences, chunk boundary incl).
LC_ALL=C grep -H -n -o 'streamneedle' big.txt >g.out 2>g.err; grc=$?
"$PRG" -H -n -o 'streamneedle' big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ "$grc" -eq 0 ] && [ ! -s p.err ] && cmp -s g.out p.out; then
    ok "PRG -o -n matches grep (5 occurrences)"
else
    bad "PRG -o -n" "exit prg=$prc grep=$grc"
    diff -au g.out p.out 2>/dev/null | head -c 2048 >&2
fi

# 3. -o -H -n -b: byte offsets absolute past chunk boundaries.
LC_ALL=C grep -H -n -b -o 'streamneedle' big.txt >g.out 2>g.err; grc=$?
"$PRG" -H -n -b -o 'streamneedle' big.txt >p.out 2>p.err </dev/null; prc=$?
printf '%s\n' 'big.txt:1:0:streamneedle' 'big.txt:16385:1048581:streamneedle' \
    'big.txt:200000:12799936:streamneedle' 'big.txt:200000:12799949:streamneedle' \
    'big.txt:270000:17279941:streamneedle' >exp_o_nb.txt
if [ "$prc" -eq 0 ] && [ "$grc" -eq 0 ] && [ ! -s p.err ] \
    && cmp -s exp_o_nb.txt p.out && cmp -s g.out p.out; then
    ok "PRG -o -n -b absolute offsets"
else
    bad "PRG -o -n -b" "exit prg=$prc grep=$grc"
    diff -au exp_o_nb.txt p.out 2>/dev/null | head -c 2048 >&2
fi

# 4. -o with -B1: before-context full line, match span only.
# rg prints the context line here; grep -o -B1 does not, so
# the expectation is explicit (context lines from the
# passthru fixture, separator between groups).
{
    printf '%s\n' 'big.txt:1:streamneedle' '--'
    sed -n '16384p' exp_passthru.txt
    printf '%s\n' 'big.txt:16385:streamneedle' '--'
    sed -n '199999p' exp_passthru.txt
    printf '%s\n' 'big.txt:200000:streamneedle' \
        'big.txt:200000:streamneedle' '--'
    sed -n '269999p' exp_passthru.txt
    printf '%s\n' 'big.txt:270000:streamneedle'
} >exp_o_b1.txt
"$PRG" -H -n -B1 -o 'streamneedle' big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_o_b1.txt p.out; then
    ok "PRG -o -B1 context lines (rg form)"
else
    bad "PRG -o -B1" "exit prg=$prc"
    diff -au exp_o_b1.txt p.out 2>/dev/null | head -c 2048 >&2
fi

# 5. -o no-match: exit 1, silent.
"$PRG" -H -o 'zzz_no_such_needle' big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 1 ] && [ ! -s p.out ] && [ ! -s p.err ]; then
    ok "PRG -o no-match exits 1 silent"
else
    bad "PRG -o no-match" "exit $prc"
fi

# --- --passthru / --stop-on-nonmatch -----------------------------------------
# 6. --passthru -H -n prints every line, ':' match / '-' non-match.
"$PRG" -H -n --passthru 'streamneedle' big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_passthru.txt p.out; then
    ok "PRG --passthru all 270000 lines byte-exact"
else
    bad "PRG --passthru" "exit $prc, lines $(lines p.out)"
    diff -au exp_passthru.txt p.out 2>/dev/null | head -c 2048 >&2
fi

# 7. --passthru --stop-on-nonmatch: match line 1, non-match line 2
#    printed, then stop.
head -n 2 exp_passthru.txt >exp_pass_stop.txt
"$PRG" -H -n --passthru --stop-on-nonmatch 'streamneedle' big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_pass_stop.txt p.out; then
    ok "PRG --passthru --stop-on-nonmatch stops after line 2"
else
    bad "PRG --passthru --stop-on-nonmatch" "exit $prc, lines $(lines p.out)"
    diff -au exp_pass_stop.txt p.out 2>/dev/null | head -c 2048 >&2
fi

# 8. --stop-on-nonmatch alone: alpha line 16384 only (beta line
#    16385 is the stopping non-match, not printed), and --stats
#    bytes searched proves the scan stopped before EOF (prefix
#    stats, docs/streaming-mainpath.md limit 1).
"$PRG" --stats -H -n --stop-on-nonmatch 'alpha' big.txt >p.out 2>p.err </dev/null; prc=$?
head -n 1 p.out >p_head.out
sed -n '16384p' exp_passthru.txt | sed 's/^big\.txt-16384-/big.txt:16384:/' >exp_alpha.txt
searched=$(awk '/bytes searched/ {print $1}' p.out)
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_alpha.txt p_head.out \
    && [ -n "$searched" ] && [ "$searched" -gt 1048576 ] && [ "$searched" -lt 17280000 ]; then
    ok "PRG --stop-on-nonmatch alpha only, stats bytes $searched < file"
else
    bad "PRG --stop-on-nonmatch" "exit $prc, searched=$searched"
    diff -au exp_alpha.txt p_head.out 2>/dev/null | head -c 2048 >&2
fi

# 9. --stop-on-nonmatch with no match at all scans to EOF, exit 1.
"$PRG" -H --stop-on-nonmatch 'zzz_no_such_needle' big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 1 ] && [ ! -s p.out ] && [ ! -s p.err ]; then
    ok "PRG --stop-on-nonmatch no-match exits 1 silent"
else
    bad "PRG --stop-on-nonmatch no-match" "exit $prc"
fi

# --- multi-pattern ------------------------------------------------------------
# 10. -e x2 line mode = grep -e x2 (5 matched lines).
LC_ALL=C grep -H -n -e 'streamneedle' -e 'secondneedle' big.txt >g.out 2>g.err; grc=$?
"$PRG" -H -n -e 'streamneedle' -e 'secondneedle' big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ "$grc" -eq 0 ] && [ ! -s p.err ] && cmp -s g.out p.out; then
    ok "PRG -e streamneedle -e secondneedle matches grep"
else
    bad "PRG multi -e" "exit prg=$prc grep=$grc"
    diff -au g.out p.out 2>/dev/null | head -c 2048 >&2
fi

# 11. -f pattern file with -o: 6 occurrences in file order.
LC_ALL=C grep -H -n -o -e 'streamneedle' -e 'secondneedle' big.txt >g.out 2>g.err; grc=$?
"$PRG" -H -n -o -f pats.txt big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ "$grc" -eq 0 ] && [ ! -s p.err ] && cmp -s g.out p.out; then
    ok "PRG -f pats.txt -o matches grep (6 occurrences)"
else
    bad "PRG multi -f -o" "exit prg=$prc grep=$grc"
    diff -au g.out p.out 2>/dev/null | head -c 2048 >&2
fi

# 12. -F multi-pattern -c: matched lines 5 (combined escaped regex).
"$PRG" -H -F -c -e 'streamneedle' -e 'secondneedle' big.txt >p.out 2>p.err </dev/null; prc=$?
printf 'big.txt:5\n' >exp_multi_c.txt
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_multi_c.txt p.out; then
    ok "PRG -F -e x2 -c count 5"
else
    bad "PRG -F multi -c" "exit $prc, got '$(cat p.out)'"
fi

# --- -U -F -o / passthru-ignored ----------------------------------------------
# 13. -U -F -o segment form with -n -b absolute offsets.
"$PRG" -H -n -b -U -F -o "$(printf 'alpha\nbeta')" big.txt >p.out 2>p.err </dev/null; prc=$?
printf '%s\n' 'big.txt:16384:1048570:alpha' 'big.txt:16385:1048576:beta' >exp_u_o.txt
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_u_o.txt p.out; then
    ok "PRG -U -F -o segments alpha/beta absolute offsets"
else
    bad "PRG -U -F -o" "exit $prc"
    diff -au exp_u_o.txt p.out 2>/dev/null | head -c 2048 >&2
fi

# 14. -U -F --passthru: passthru ignored in multiline (buffered
#     parity), touched lines only.
"$PRG" -H -U -F --passthru "$(printf 'alpha\nbeta')" big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_alpha_beta.txt p.out; then
    ok "PRG -U -F --passthru ignored, touched lines only"
else
    bad "PRG -U -F --passthru" "exit $prc, lines $(lines p.out)"
    diff -au exp_alpha_beta.txt p.out 2>/dev/null | head -c 2048 >&2
fi

# --- UTF-16 / BOM decode -------------------------------------------------------
# 15. Explicit UTF-16LE: decoded lines, CR of line 1 kept.
"$PRG" -H -n --encoding utf-16le 'streamneedle' le_big.txt >p.out 2>p.err </dev/null; prc=$?
awk '
    function pad(s) { while (length(s) < 63) s = s "x"; return s }
    function pad62(s) { while (length(s) < 62) s = s "x"; return s }
    BEGIN {
        print "le_big.txt:1:" pad62("streamneedle head") "\r"
        print "le_big.txt:100000:" pad("streamneedle streamneedle")
        print "le_big.txt:140000:" pad("tail streamneedle")
    }
' >exp_le_n.txt
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_le_n.txt p.out; then
    ok "PRG -E utf-16le decoded lines 1/100000/140000, CR kept"
else
    bad "PRG -E utf-16le" "exit $prc"
    diff -au exp_le_n.txt p.out 2>/dev/null | head -c 2048 >&2
fi

# 16. Auto BOM: same file, no -E, decodes (was raw/mmap before).
"$PRG" -H -n 'streamneedle' le_big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_le_n.txt p.out; then
    ok "PRG auto UTF-16LE BOM decoded streaming"
else
    bad "PRG auto UTF-16LE BOM" "exit $prc"
    diff -au exp_le_n.txt p.out 2>/dev/null | head -c 2048 >&2
fi

# 17. BOM wins over conflicting label: -E utf-16be on LE BOM file.
"$PRG" -H -n --encoding utf-16be 'streamneedle' le_big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_le_n.txt p.out; then
    ok "PRG BOM wins over -E utf-16be label"
else
    bad "PRG BOM over label" "exit $prc"
fi

# 18. Explicit UTF-16BE, no BOM.
"$PRG" -H -n --encoding utf-16be 'streamneedle' be_big.txt >p.out 2>p.err </dev/null; prc=$?
awk '
    function pad(s) { while (length(s) < 63) s = s "x"; return s }
    BEGIN {
        print "be_big.txt:1:" pad("streamneedle head")
        print "be_big.txt:140000:" pad("tail streamneedle")
    }
' >exp_be_n.txt
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_be_n.txt p.out; then
    ok "PRG -E utf-16be decoded lines 1/140000"
else
    bad "PRG -E utf-16be" "exit $prc"
    diff -au exp_be_n.txt p.out 2>/dev/null | head -c 2048 >&2
fi

# 19. UTF-16LE -o -n -b: offsets in decoded UTF-8 coordinates.
"$PRG" -H -n -b -o --encoding utf-16le 'streamneedle' le_big.txt >p.out 2>p.err </dev/null; prc=$?
printf '%s\n' 'le_big.txt:1:0:streamneedle' 'le_big.txt:100000:6399936:streamneedle' \
    'le_big.txt:100000:6399949:streamneedle' 'le_big.txt:140000:8959941:streamneedle' >exp_le_o.txt
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_le_o.txt p.out; then
    ok "PRG -E utf-16le -o decoded byte offsets"
else
    bad "PRG -E utf-16le -o" "exit $prc"
    diff -au exp_le_o.txt p.out 2>/dev/null | head -c 2048 >&2
fi

# 20. UTF-8 BOM stripped streaming: ^streamneedle hits line 1
#     (and 200000, which also starts with the needle).
"$PRG" -H -n '^streamneedle' u8bom_big.txt >p.out 2>p.err </dev/null; prc=$?
awk '
    function pad(s) { while (length(s) < 63) s = s "x"; return s }
    BEGIN {
        print "u8bom_big.txt:1:" pad("streamneedle head")
        print "u8bom_big.txt:200000:" pad("streamneedle streamneedle")
    }
' >exp_u8bom.txt
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_u8bom.txt p.out; then
    ok "PRG UTF-8 BOM stripped, anchor hits line 1"
else
    bad "PRG UTF-8 BOM" "exit $prc"
    diff -au exp_u8bom.txt p.out 2>/dev/null | head -c 2048 >&2
fi

# 21. Regex -U (mmap fallback, documented non-streaming): output
#     still exact. Pins fallback correctness, not memory.
"$PRG" -H -U "$(printf 'alpha\nbeta')" big.txt >p.out 2>p.err </dev/null; prc=$?
if [ "$prc" -eq 0 ] && [ ! -s p.err ] && cmp -s exp_alpha_beta.txt p.out; then
    ok "PRG -U regex fallback output exact"
else
    bad "PRG -U regex fallback" "exit $prc"
    diff -au exp_alpha_beta.txt p.out 2>/dev/null | head -c 2048 >&2
fi

echo "verify_streaming_step11: PASS $pass FAIL $fail"
if [ "$fail" -eq 0 ]; then
    echo "STREAMING STEP11 OK $pass/$((pass + fail))"
else
    echo "STREAMING STEP11 FAIL $pass/$((pass + fail))"
fi
[ "$fail" -eq 0 ]
