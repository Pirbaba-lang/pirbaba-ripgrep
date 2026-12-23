#!/bin/sh
# verify_step28.sh -- Step 28 gate: interval zero-VM prefix
# matcher, runchoice_the VM skip, single-pattern scoring,
# span output prefix/plain cache.
set -u
unset RIPGREP_CONFIG_PATH
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step28.XXXXXX") || { echo "VERIFY STEP28 0/1"; exit 1; }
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
        echo "PASS verify_step28/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step28/$_name: exit $_code (want $_want)"
        echo "--- expected ---"; cat "$tmp/exp"
        echo "--- actual ---"; cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}
check version 0 'pirbaba-ripgrep 0.28.0 (Step 28)\n' --version

# Interval zero-VM: line/span/count/invert/context.
printf 'the lazy dog 1\ncatapult here\na bird flies\nplain line\nxdog cat\n' >cx.txt
check interval_line 0 'cx.txt:the lazy dog 1\ncx.txt:catapult here\ncx.txt:a bird flies\ncx.txt:xdog cat\n' '[a-z]{0,3}dog|cat|bird|fish' cx.txt
check interval_span 0 'cx.txt:dog\ncx.txt:cat\ncx.txt:bird\ncx.txt:xdog\ncx.txt:cat\n' -o '[a-z]{0,3}dog|cat|bird|fish' cx.txt
check interval_count 0 'cx.txt:5\n' --count-matches '[a-z]{0,3}dog|cat|bird|fish' cx.txt
check interval_invert 0 'cx.txt:plain line\n' -v '[a-z]{0,3}dog|cat|bird|fish' cx.txt
printf 'xxdog\ndog\nplain\n' >v.txt
check interval_context 0 'v.txt:xxdog\nv.txt:dog\n' -B 1 '[a-z]{0,3}dog|cat' v.txt
printf 'dogdog\nxdogdog\n' >dd.txt
# Greedy {0,3} dogdog-e prefix dog + run dog = ek match (rg-o tai).
check interval_repeat_span 0 'dd.txt:dogdog\ndd.txt:xdog\ndd.txt:dog\n' -o '[a-z]{0,3}dog|cat' dd.txt
check interval_repeat_count 0 'dd.txt:3\n' --count-matches '[a-z]{0,3}dog|cat' dd.txt

# Greedy/lazy preferred end, overlapping run.
printf 'aaaa\naaaaa\n' >ov.txt
check greedy_overlap 0 'ov.txt:aaaa\nov.txt:aaaaa\n' -o 'a{0,3}aa|cat' ov.txt
check lazy_overlap 0 'ov.txt:aa\nov.txt:aa\nov.txt:aa\nov.txt:aa\n' -o 'a{0,3}?aa|cat' ov.txt
printf 'xdog\nadogdog\n' >lz.txt
check lazy_class 0 'lz.txt:xdog\nlz.txt:adog\nlz.txt:dog\n' -o '[a-z]{0,3}?dog|cat' lz.txt
printf 'aaaaaa\naaaa\n' >ov2.txt
check greedy_exact_range 0 'ov2.txt:aaaaa\nov2.txt:aaaa\n' -o 'a{2,3}aa|cat' ov2.txt

# Brace-lazy VM fallback-eo lazy (Step 28 rx_repeat fix).
check brace_lazy_fallback 0 'ov.txt:aa\nov.txt:aa\nov.txt:aa\nov.txt:aa\n' -o 'a{0,3}?aa|dog.*' ov.txt
printf 'aaaaa\n' >bl.txt
check brace_lazy_star 0 'bl.txt:aaaa\n' -o 'a{2,}?aa|cat' bl.txt
printf 'xdog\n' >tie.txt
check brace_lazy_exact_nomatch 1 '' -o 'a{2}?aa|cat' tie.txt
printf 'xhaystack\nhaystack\n' >k0.txt
check single_kind0_span 0 'k0.txt:xhaystack\nk0.txt:haystack\n' -o '.*haystack' k0.txt
printf 'xdog\ndog\n' >k0b.txt
# [a-z]+ age lagbei: khali dog match na, shudhu xdog.
check single_kind0_count 0 'k0b.txt:1\n' --count-matches '[a-z]+dog' k0b.txt

# Branch order vs earliest start.
printf 'xdog\n' >tie.txt
check tie_interval_first 0 'tie.txt:xdog\n' -o '[a-z]{0,3}dog|dog' tie.txt
check tie_pure_first 0 'tie.txt:xdog\n' -o 'dog|[a-z]{0,3}dog' tie.txt
printf 'xdog cat\ncat xdog\n' >ord.txt
check earliest_start 0 'ord.txt:xdog\nord.txt:cat\nord.txt:cat\nord.txt:xdog\n' -o 'cat|[a-z]{0,3}dog' ord.txt

# Run-choice the: desc prefix literal+class, VM skip poth.
printf 'thedog\nthexdog\nthe lazy dog\ncat\n' >rc.txt
check runchoice_the_span 0 'rc.txt:thedog\nrc.txt:thexdog\nrc.txt:cat\n' -o 'the[a-z]{0,3}dog|cat|bird|fish' rc.txt
check runchoice_the_line 0 'rc.txt:thedog\nrc.txt:thexdog\nrc.txt:cat\n' 'the[a-z]{0,3}dog|cat|bird|fish' rc.txt
check runchoice_the_count 0 'rc.txt:3\n' --count-matches 'the[a-z]{0,3}dog|cat|bird|fish' rc.txt
check runchoice_the_nomatch 1 '' -c 'the[a-z]{0,3}dogzzz|catzzz' rc.txt

# Single-pattern scoring: alt table count 1.
printf 'xdog\ndog\nplain\n' >s1.txt
check single_interval_span 0 's1.txt:xdog\ns1.txt:dog\n' -o '[a-z]{0,3}dog' s1.txt
check single_interval_count 0 's1.txt:2\n' --count-matches '[a-z]{0,3}dog' s1.txt
check single_interval_line 0 's1.txt:xdog\ns1.txt:dog\n' '[a-z]{0,3}dog' s1.txt
printf 'thedog\nthe lazy dog\nthexdog\n' >s2.txt
check single_the_span 0 's2.txt:thedog\ns2.txt:thexdog\n' -o 'the[a-z]{0,3}dog' s2.txt
printf 'finds the needle in the haystack\nneedle only\nhaystack only\n' >s3.txt
check single_needle_haystack_span 0 's3.txt:needle in the haystack\n' -o 'needle.*haystack' s3.txt
check single_needle_haystack_count 0 's3.txt:1\n' --count-matches 'needle.*haystack' s3.txt
printf 'needles\nneedle\nxneedle\n' >s4.txt
check single_pure_span 0 's4.txt:needle\ns4.txt:needle\ns4.txt:needle\n' -o 'needle' s4.txt
check single_pure_word 0 's4.txt:needle\n' -w -o 'needle' s4.txt
check single_pure_exact 0 's4.txt:needle\n' -x 'needle' s4.txt
printf 'catapult dog\ndog cat\n' >s5.txt
check single_suffix_span 0 's5.txt:catapult dog\ns5.txt:cat\n' -o 'cat.*' s5.txt
check single_pcre2_gate 0 's3.txt:finds the needle in the haystack\ns3.txt:needle only\n' -P 'needl(?=e)' s3.txt

# Prefix atom shapes: digit range, exact quant, class escape,
# multi-atom, lazy multi-atom.
printf '1cat\n12cat\n12345cat\ndog\n' >n.txt
check digit_range_span 0 'n.txt:12cat\nn.txt:2345cat\nn.txt:dog\n' -o '[0-9]{2,4}cat|dog' n.txt
printf 'xydog\nzdog\ncat\n' >q.txt
check exact_quant_span 0 'q.txt:xydog\nq.txt:cat\n' -o '[a-z]{2}dog|cat' q.txt
printf ']dog\nadog\ndog\n' >esc.txt
check class_esc_span 0 'esc.txt:]dog\nesc.txt:adog\nesc.txt:dog\n' -o '[\]a]{0,2}dog|cat' esc.txt
printf 'ab12cat\nabcat\nab123cat\n' >ma.txt
check multi_atom_span 0 'ma.txt:ab12cat\n' -o 'ab[0-9]{1,2}cat|dog' ma.txt
printf 'a12cat\nacat\n' >ma2.txt
check lazy_multi_atom 0 'ma2.txt:a12cat\nma2.txt:acat\n' -o 'a[0-9]{0,2}?cat|dog' ma2.txt
printf 'x.cat\nxcat\n' >lit.txt
check escaped_literal_prefix 0 'lit.txt:x.cat\n' -o 'x\.[a-z]{0,2}cat|dog' lit.txt

# Fallback shapes ortho ek-i: neg class, group, icase, -w/-x,
# unicode prefix, unicode text.
printf 'xcat\ncat\n9cat\n' >neg.txt
check neg_class_fallback 0 'neg.txt:xcat\nneg.txt:cat\nneg.txt:cat\n' -o '[^0-9]{0,2}cat|dog' neg.txt
printf 'xdog\ndog\n' >g.txt
check group_fallback 0 'g.txt:xdog\n' -o '([a-z]{1,2})dog|cat' g.txt
printf 'xDoG cAt\n' >i.txt
check icase_fallback 0 'i.txt:xDoG\ni.txt:cAt\n' -i -o '[A-Z]{0,3}DOG|CAT' i.txt
printf 'xdog dog cat\n' >w.txt
check interval_word 0 'w.txt:xdog\nw.txt:dog\nw.txt:cat\n' -w -o '[a-z]{0,3}dog|cat' w.txt
printf 'xdog\ncat\ndogx\n' >x.txt
check interval_exact_line 0 'x.txt:xdog\nx.txt:cat\n' -x '[a-z]{0,3}dog|cat' x.txt
# dash printf \xHH bojhe na (literal backslash-x jeto, rx parse
# error); octal \303\251 = UTF-8 c3 a9 (e-acute), %b-teo chole.
printf '\303\251xdog cat\n' >u.txt
check unicode_text_span 0 'u.txt:xdog\nu.txt:cat\n' -o '[a-z]{0,3}dog|cat' u.txt
printf '\303\251xdog cat\n' >u2.txt
check unicode_prefix_fallback 0 'u2.txt:\303\251xdog\nu2.txt:cat\n' -o "$(printf '\303\251[a-z]{0,3}dog|cat')" u2.txt

# Span output prefix cache: ek file onek line, porer file,
# lineno cache-e bhul na.
printf 'cat one\ncat two\ncat three\n' >p1.txt
printf 'dog one\ndog two\n' >p2.txt
check prefix_cache_files 0 'p1.txt:cat\np1.txt:cat\np1.txt:cat\np2.txt:dog\np2.txt:dog\n' -o 'cat|dog' p1.txt p2.txt
check prefix_lineno 0 'p1.txt:1:cat\np1.txt:2:cat\np1.txt:3:cat\n' -n -o 'cat|dog' p1.txt
check prefix_cache_after_lineno 0 'p1.txt:cat\np1.txt:cat\np1.txt:cat\n' -o 'cat|dog' p1.txt

# Parallel identity: interval + single + runchoice, worker reset.
mkdir -p manyd
i=1
while [ "$i" -le 40 ]; do
    printf 'plain line\nthe lazy dog %s\nneedle in the haystack %s\nxdog cat %s\n' "$i" "$i" "$i" >"manyd/f$i.txt"
    i=$((i + 1))
done
"$PRG" -j 1 -o '[a-z]{0,3}dog|cat|bird|fish' manyd >j1.out 2>j1.err; a=$?
"$PRG" -o '[a-z]{0,3}dog|cat|bird|fish' manyd >auto.out 2>auto.err; b=$?
"$PRG" -j 4 --count-matches 'the[a-z]{0,3}dog|cat|bird|fish' manyd >j4.out 2>j4.err; c=$?
"$PRG" -j 1 --count-matches 'the[a-z]{0,3}dog|cat|bird|fish' manyd >j1c.out 2>j1c.err; d=$?
"$PRG" -j 4 -o '[a-z]{0,3}dog' manyd >j4s.out 2>j4s.err; e=$?
"$PRG" -j 1 -o '[a-z]{0,3}dog' manyd >j1s.out 2>j1s.err; f=$?
if [ "$a" -eq 0 ] && [ "$b" -eq 0 ] && [ "$c" -eq 0 ] && [ "$d" -eq 0 ] && [ "$e" -eq 0 ] && [ "$f" -eq 0 ] && cmp -s j1.out auto.out && cmp -s j1c.out j4.out && cmp -s j1s.out j4s.out; then
    echo "PASS verify_step28/parallel_identity"; pass=$((pass + 1))
else
    echo "FAIL verify_step28/parallel_identity: j1=$a auto=$b j4=$c j1c=$d j4s=$e j1s=$f"
    echo "--- j1 vs auto diff ---"; diff j1.out auto.out | head -n 20
    echo "--- j1c vs j4 diff ---"; diff j1c.out j4.out | head -n 20
    echo "--- j1s vs j4s diff ---"; diff j1s.out j4s.out | head -n 20
    fail=$((fail + 1))
fi

total=$((pass + fail))
echo "VERIFY STEP28 $pass/$total"
[ "$fail" -eq 0 ]
