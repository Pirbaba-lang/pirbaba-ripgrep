#!/bin/sh
# verify_step24.sh -- Step 24 gate: alt branch-hit span,
# candidate count cache dedup, complex branch required run.
set -u
unset RIPGREP_CONFIG_PATH
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step24.XXXXXX") || { echo "VERIFY STEP24 0/1"; exit 1; }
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
        echo "PASS verify_step24/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step24/$_name: exit $_code (want $_want)"
        echo "--- expected ---"; cat "$tmp/exp"
        echo "--- actual ---"; cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}
check version 0 'pirbaba-ripgrep 0.27.0 (Step 27)\n' --version

printf 'the cat sat\nhot dog stand\ndogdog catcat\nnothing here\nCAT upper\ncats and cat\n' >alt.txt
check alt_count_matches 0 'alt.txt:8\n' --count-matches 'cat|dog' alt.txt
check alt_only_dense 0 'alt.txt:cat\nalt.txt:dog\nalt.txt:dog\nalt.txt:dog\nalt.txt:cat\nalt.txt:cat\nalt.txt:cat\nalt.txt:cat\n' -o 'cat|dog' alt.txt
printf 'cats\n' >cats.txt
check alt_tie_short_first 0 'cats.txt:cat\n' -o 'cat|cats' cats.txt
check alt_tie_long_first 0 'cats.txt:cats\n' -o 'cats|cat' cats.txt
check alt_tie_count 0 'cats.txt:1\n' --count-matches 'cat|cats' cats.txt
printf 'xcat at\n' >prio.txt
check alt_leftmost 0 'prio.txt:cat\nprio.txt:at\n' -o 'at|cat' prio.txt
printf 'CAT upper\n' >upper.txt
check alt_icase_only 0 'upper.txt:CAT\n' -i -o 'cat|dog' upper.txt
check alt_icase_count 0 'alt.txt:9\n' -i --count-matches 'cat|dog' alt.txt

# Complex branch required-run gate: fol VM-i thik kore.
printf 'catapult\ndog\nbird123\n123bird\nfish\nplain\ncat\n' >cx.txt
check cx_dotstar 0 'cx.txt:catapult\ncx.txt:dog\ncx.txt:cat\n' 'cat.*|dog' cx.txt
check cx_dotstar_count 0 'cx.txt:3\n' -c 'cat.*|dog' cx.txt
check cx_class_prefix 0 'cx.txt:bird123\ncx.txt:123bird\n' '[0-9]+bird|bird[0-9]+' cx.txt
check cx_optional 0 'cx.txt:catapult\ncx.txt:cat\n' 'cat?|zzz' cx.txt
check cx_brace_zero 0 'cx.txt:catapult\ncx.txt:dog\ncx.txt:cat\n' 'ca{0,2}t|dog' cx.txt
check cx_brace_min 0 'cx.txt:catapult\ncx.txt:cat\n' 'ca{1,2}t|zzz' cx.txt
check cx_group_skip 0 'cx.txt:bird123\ncx.txt:123bird\n' '(?:cat|dog)bird|bird' cx.txt
check cx_anchor_complex 0 'cx.txt:catapult\ncx.txt:fish\ncx.txt:cat\n' '^cat.*|fish$' cx.txt
check cx_nomatch 1 '' -c 'qqq.*|www[0-9]+' cx.txt
check cx_only 0 'cx.txt:catapult\ncx.txt:dog\ncx.txt:cat\n' -o 'cat.*|dog' cx.txt
check cx_count_matches 0 'cx.txt:3\n' --count-matches 'cat.*|dog' cx.txt
check cx_icase 0 'alt.txt:5\n' -i -c 'CAT.*|DOG' alt.txt
check cx_word 0 'alt.txt:the cat sat\nalt.txt:hot dog stand\nalt.txt:dogdog catcat\nalt.txt:cats and cat\n' -w 'cat.*|dog' alt.txt

# stats + count-matches combo: cache dedup fol bodlay na.
"$PRG" --stats --count-matches 'cat|dog' alt.txt >combo.out 2>combo.err; code=$?
if [ "$code" -eq 0 ] && grep -q 'alt.txt:8' combo.out && grep -q '8 matches' combo.out; then
    echo "PASS verify_step24/stats_cm_combo"; pass=$((pass + 1))
else
    echo "FAIL verify_step24/stats_cm_combo: exit $code"; cat combo.out; cat combo.err
    fail=$((fail + 1))
fi

# Parallel identity -o + count-matches.
mkdir -p many
i=1
while [ "$i" -le 40 ]; do
    printf 'plain line\ndogdog cat %s\ncat.* dog %s\n' "$i" "$i" >"many/f$i.txt"
    i=$((i + 1))
done
"$PRG" -j 1 -o 'cat|dog' many >j1.out 2>j1.err; a=$?
"$PRG" -o 'cat|dog' many >auto.out 2>auto.err; b=$?
"$PRG" -j 4 --count-matches 'cat|dog' many >j4.out 2>j4.err; c=$?
"$PRG" -j 1 --count-matches 'cat|dog' many >j1c.out 2>j1c.err; d=$?
if [ "$a" -eq 0 ] && [ "$b" -eq 0 ] && [ "$c" -eq 0 ] && [ "$d" -eq 0 ] && cmp -s j1.out auto.out && cmp -s j1c.out j4.out && [ "$(wc -l <j1.out)" -eq 200 ]; then
    echo "PASS verify_step24/alt_parallel_identity"; pass=$((pass + 1))
else
    echo "FAIL verify_step24/alt_parallel_identity: j1=$a auto=$b j4=$c j1c=$d lines=$(wc -l <j1.out)"
    fail=$((fail + 1))
fi

total=$((pass + fail))
echo "VERIFY STEP24 $pass/$total"
[ "$fail" -eq 0 ]
