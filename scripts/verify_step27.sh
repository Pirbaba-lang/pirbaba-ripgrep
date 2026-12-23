#!/bin/sh
# verify_step27.sh -- Step 27 gate: class-skip root fix,
# run-choice scoring, anchored definitive span seed.
set -u
unset RIPGREP_CONFIG_PATH
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step27.XXXXXX") || { echo "VERIFY STEP27 0/1"; exit 1; }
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
        echo "PASS verify_step27/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step27/$_name: exit $_code (want $_want)"
        echo "--- expected ---"; cat "$tmp/exp"
        echo "--- actual ---"; cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}
check version 0 'pirbaba-ripgrep 0.28.0 (Step 28)\n' --version

# Class prefix interval (root fix): line/span/count/invert.
printf 'the lazy dog 1\ncatapult here\na bird flies\nplain line\nxdog cat\n' >cx.txt
check class_line 0 'cx.txt:the lazy dog 1\ncx.txt:catapult here\ncx.txt:a bird flies\ncx.txt:xdog cat\n' '[a-z]{0,3}dog|cat|bird|fish' cx.txt
check class_span 0 'cx.txt:dog\ncx.txt:cat\ncx.txt:bird\ncx.txt:xdog\ncx.txt:cat\n' -o '[a-z]{0,3}dog|cat|bird|fish' cx.txt
check class_count 0 'cx.txt:5\n' --count-matches '[a-z]{0,3}dog|cat|bird|fish' cx.txt
check class_count_lines 0 'cx.txt:4\n' -c '[a-z]{0,3}dog|cat|bird|fish' cx.txt
check class_invert 0 'cx.txt:plain line\n' -v '[a-z]{0,3}dog|cat|bird|fish' cx.txt
check class_nomatch 1 '' -c '[a-z]{0,3}dogzzz|catzzz|birdzzz|fishzzz' cx.txt
printf '1cat\n12cat\n12345cat\ndog\n' >n.txt
check class_digit_span 0 'n.txt:12cat\nn.txt:2345cat\nn.txt:dog\n' -o '[0-9]{2,4}cat|dog' n.txt
printf 'xcat\ncat\n9cat\n' >neg.txt
check class_neg_span 0 'neg.txt:xcat\nneg.txt:cat\nneg.txt:cat\n' -o '[^0-9]{0,2}cat|dog' neg.txt
printf ']dog\nadog\ndog\n' >esc.txt
check class_esc_bracket 0 'esc.txt:]dog\nesc.txt:adog\nesc.txt:dog\n' -o '[\]a]{0,2}dog|cat' esc.txt
check class_first_bracket 0 'esc.txt:]dog\nesc.txt:adog\nesc.txt:dog\n' -o '[]a]{0,2}dog|cat' esc.txt
printf 'xydog\nzdog\ncat\n' >q.txt
check class_exact_quant 0 'q.txt:xydog\nq.txt:cat\n' -o '[a-z]{2}dog|cat' q.txt
printf 'xdog\ndog\n' >g.txt
check class_group 0 'g.txt:xdog\n' -o '([a-z]{1,2})dog|cat' g.txt

# Run-choice scoring: eligible/proof run jite, ortho ek-i.
printf 'thedog\nthexdog\nthe lazy dog\ncat\n' >rc.txt
check runchoice_the_span 0 'rc.txt:thedog\nrc.txt:thexdog\nrc.txt:cat\n' -o 'the[a-z]{0,3}dog|cat' rc.txt
check runchoice_the_line 0 'rc.txt:thedog\nrc.txt:thexdog\nrc.txt:cat\n' 'the[a-z]{0,3}dog|cat' rc.txt
printf 'finds the needle in the haystack\nneedle only\nhaystack only\ncat\n' >nh.txt
check runchoice_needle_span 0 'nh.txt:needle in the haystack\nnh.txt:cat\n' -o 'needle.*haystack|cat' nh.txt
check runchoice_needle_count 0 'nh.txt:2\n' --count-matches 'needle.*haystack|cat|bird|fish' nh.txt
printf 'catdog\ndogcat\n' >cd.txt
check runchoice_cat_dog 0 'cd.txt:catdog\ncd.txt:dogcat\n' -o 'cat.*dog|dogcat' cd.txt

# Anchored definitive: nomatch/span-tail, kind-0 fallback.
printf 'cat dog cat\ndogdog\nplain\n' >tail.txt
check span_tail_only 0 'tail.txt:cat dog cat\ntail.txt:dog\ntail.txt:dog\n' -o 'cat.*|dog' tail.txt
check span_tail_count 0 'tail.txt:3\n' --count-matches 'cat.*|dog' tail.txt
check anchored_nomatch_span 1 '' -o '[a-z]{0,3}dogzzz|catzzz' tail.txt
printf 'xdog\ncat\n' >u.txt
check kind0_unbounded 0 'u.txt:xdog\nu.txt:cat\n' -o '[a-z]+dog|cat' u.txt
check kind0_posix 0 'u.txt:xdog\nu.txt:cat\n' -o '[[:alpha:]]+dog|cat' u.txt
printf 'xdog dog cat\n' >w.txt
check class_word 0 'w.txt:xdog\nw.txt:dog\nw.txt:cat\n' -w -o '[a-z]{0,3}dog|cat' w.txt
printf 'xdog\ncat\ndogx\n' >x.txt
check class_exact_line 0 'x.txt:xdog\nx.txt:cat\n' -x '[a-z]{0,3}dog|cat' x.txt
printf 'xDoG cAt\n' >i.txt
check class_icase 0 'i.txt:xDoG\ni.txt:cAt\n' -i -o '[A-Z]{0,3}DOG|CAT' i.txt
printf 'xdog\nx cat\n' >a.txt
check class_caret 0 'a.txt:xdog\na.txt:cat\n' -o '^[a-z]{0,3}dog|cat' a.txt
printf 'xdog y\nxdog\n' >d.txt
check class_dollar 0 'd.txt:xdog\n' -o '[a-z]{0,3}dog$|cat' d.txt
printf 'adog\ncat\n' >len1.txt
check branch_len1 0 'len1.txt:a\nlen1.txt:dog\nlen1.txt:cat\n' -o 'a|dog|cat' len1.txt
printf 'xxdog\ndog\nplain\n' >v.txt
check class_context 0 'v.txt:xxdog\nv.txt:dog\n' -B 1 '[a-z]{0,3}dog|cat' v.txt

# Parallel identity: class interval + run-choice, worker reset.
mkdir -p manyd
i=1
while [ "$i" -le 40 ]; do
    printf 'plain line\nthe lazy dog %s\nneedle in the haystack %s\n' "$i" "$i" >"manyd/f$i.txt"
    i=$((i + 1))
done
"$PRG" -j 1 -o '[a-z]{0,3}dog|cat|bird|fish' manyd >j1.out 2>j1.err; a=$?
"$PRG" -o '[a-z]{0,3}dog|cat|bird|fish' manyd >auto.out 2>auto.err; b=$?
"$PRG" -j 4 --count-matches 'needle.*haystack|cat|bird|fish' manyd >j4.out 2>j4.err; c=$?
"$PRG" -j 1 --count-matches 'needle.*haystack|cat|bird|fish' manyd >j1c.out 2>j1c.err; d=$?
if [ "$a" -eq 0 ] && [ "$b" -eq 0 ] && [ "$c" -eq 0 ] && [ "$d" -eq 0 ] && cmp -s j1.out auto.out && cmp -s j1c.out j4.out; then
    echo "PASS verify_step27/parallel_identity"; pass=$((pass + 1))
else
    echo "FAIL verify_step27/parallel_identity: j1=$a auto=$b j4=$c j1c=$d"
    echo "--- j1 vs auto diff ---"; diff j1.out auto.out | head -n 20
    echo "--- j1c vs j4 diff ---"; diff j1c.out j4.out | head -n 20
    fail=$((fail + 1))
fi

total=$((pass + fail))
echo "VERIFY STEP27 $pass/$total"
[ "$fail" -eq 0 ]
