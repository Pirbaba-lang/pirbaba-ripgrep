#!/bin/sh
# verify_step25.sh -- Step 25 gate: complex branch-anchored
# verify (required-hit theke VM) + span output batching.
set -u
unset RIPGREP_CONFIG_PATH
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step25.XXXXXX") || { echo "VERIFY STEP25 0/1"; exit 1; }
tmp=$(CDPATH= cd -- "$tmp" && pwd) || exit 1
trap 'rm -rf "$tmp"' EXIT
cd "$tmp" || exit 1
pass=0; fail=0
check() {
    _name=$1; _want=$2; _exp=$3; shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_step25/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step25/$_name: exit $_code (want $_want)"
        echo "--- expected ---"; cat "$tmp/exp"
        echo "--- actual ---"; cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}
check version 0 'pirbaba-ripgrep 0.28.0 (Step 28)\n' --version

printf 'the quick brown fox jumps over the lazy dog 1\ncatapult here\na bird flies\nfish and chips\nplain line\nCAT upper\ndogdog catcat\n' >cx.txt
check cx_line 0 'cx.txt:the quick brown fox jumps over the lazy dog 1\ncx.txt:catapult here\ncx.txt:a bird flies\ncx.txt:fish and chips\ncx.txt:dogdog catcat\n' 'cat.*|dog|bird|fish' cx.txt
check cx_only 0 'cx.txt:dog\ncx.txt:catapult here\ncx.txt:bird\ncx.txt:fish\ncx.txt:dog\ncx.txt:dog\ncx.txt:catcat\n' -o 'cat.*|dog|bird|fish' cx.txt
check cx_count 0 'cx.txt:5\n' -c 'cat.*|dog|bird|fish' cx.txt
check cx_count_matches 0 'cx.txt:7\n' --count-matches 'cat.*|dog|bird|fish' cx.txt
check cx_icase 0 'cx.txt:6\n' -i -c 'CAT.*|DOG|BIRD|FISH' cx.txt
check cx_icase_only 0 'cx.txt:catapult here\ncx.txt:CAT upper\ncx.txt:catcat\n' -i -o 'cat.*|zzz' cx.txt
check cx_word 0 'cx.txt:the quick brown fox jumps over the lazy dog 1\ncx.txt:catapult here\ncx.txt:a bird flies\ncx.txt:fish and chips\ncx.txt:dogdog catcat\n' -w 'cat.*|dog|bird|fish' cx.txt
check cx_anchor 0 'cx.txt:catapult here\ncx.txt:fish and chips\n' '^cat.*|^fish' cx.txt
check cx_dollar 0 'cx.txt:catapult here\n' 'cat.*here$|dog$' cx.txt
check cx_late_hit 0 'cx.txt:catapult here\ncx.txt:dogdog catcat\n' 'cat.*|dogdog' cx.txt
check cx_fail_then_hit 0 'cx.txt:the quick brown fox jumps over the lazy dog 1\ncx.txt:dogdog catcat\n' 'cat.*zzz|dog' cx.txt
check cx_nomatch 1 '' -c 'cat.*zzz|dogzzz|birdzzz' cx.txt
check cx_group 0 'cx.txt:the quick brown fox jumps over the lazy dog 1\ncx.txt:catapult here\ncx.txt:dogdog catcat\n' '(cat.*)|(dog)' cx.txt
check cx_noncapture 0 'cx.txt:catapult here\ncx.txt:dogdog catcat\n' '(?:cat.*)|zzz' cx.txt
check cx_plus_prefix 0 'cx.txt:catapult here\ncx.txt:dogdog catcat\n' 'ca+t.*|dogdog' cx.txt
check cx_optional_tail 0 'cx.txt:catapult here\ncx.txt:dogdog catcat\n' 'cats*.*|dogdog' cx.txt
check cx_nonprefix_fallback 0 'cx.txt:a bird flies\n' '[0-9]+bird|bird' cx.txt
check cx_invert 0 'cx.txt:plain line\ncx.txt:CAT upper\n' -v 'cat.*|dog|bird|fish' cx.txt
check cx_context 0 'cx.txt-CAT upper\ncx.txt:dogdog catcat\n' -B 1 'dogdog' cx.txt

# Span batching: path/lineno prefix cache + ek write.
printf 'cat dog cat dog\nno match\ndog cat\n' >span.txt
check span_plain 0 'span.txt:cat\nspan.txt:dog\nspan.txt:cat\nspan.txt:dog\nspan.txt:dog\nspan.txt:cat\n' -o 'cat|dog' span.txt
check span_lineno 0 'span.txt:1:cat\nspan.txt:1:dog\nspan.txt:1:cat\nspan.txt:1:dog\nspan.txt:3:dog\nspan.txt:3:cat\n' -n -o 'cat|dog' span.txt
check span_nofilename 0 'cat\ndog\ncat\ndog\ndog\ncat\n' --no-filename -o 'cat|dog' span.txt
check span_complex 0 'span.txt:cat dog cat dog\nspan.txt:dog\nspan.txt:cat\n' -o 'cat.*|dog' span.txt
printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa cat\n' >long.txt
check span_long_prefix 0 'long.txt:cat\n' -o 'cat|dog' long.txt

# Parallel identity: complex -o + count, worker prefix cache alada.
mkdir -p many
i=1
while [ "$i" -le 40 ]; do
    printf 'plain line\ndogdog cat %s\ncat.* dog %s\n' "$i" "$i" >"many/f$i.txt"
    i=$((i + 1))
done
"$PRG" -j 1 -o 'cat.*|dog' many >j1.out 2>j1.err; a=$?
"$PRG" -o 'cat.*|dog' many >auto.out 2>auto.err; b=$?
"$PRG" -j 4 -n -o 'cat|dog' many >j4.out 2>j4.err; c=$?
"$PRG" -j 1 -n -o 'cat|dog' many >j1n.out 2>j1n.err; d=$?
if [ "$a" -eq 0 ] && [ "$b" -eq 0 ] && [ "$c" -eq 0 ] && [ "$d" -eq 0 ] && cmp -s j1.out auto.out && cmp -s j1n.out j4.out; then
    echo "PASS verify_step25/parallel_identity"; pass=$((pass + 1))
else
    echo "FAIL verify_step25/parallel_identity: j1=$a auto=$b j4=$c j1n=$d"
    fail=$((fail + 1))
fi

total=$((pass + fail))
echo "VERIFY STEP25 $pass/$total"
[ "$fail" -eq 0 ]
