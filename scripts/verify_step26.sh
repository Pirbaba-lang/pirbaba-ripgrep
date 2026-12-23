#!/bin/sh
# verify_step26.sh -- Step 26 gate: per-branch kind pure
# zero-VM, prefix-interval anchored, occurrence hit cache.
set -u
unset RIPGREP_CONFIG_PATH
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step26.XXXXXX") || { echo "VERIFY STEP26 0/1"; exit 1; }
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
        echo "PASS verify_step26/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step26/$_name: exit $_code (want $_want)"
        echo "--- expected ---"; cat "$tmp/exp"
        echo "--- actual ---"; cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}
check version 0 'pirbaba-ripgrep 0.28.0 (Step 28)\n' --version

printf 'the quick brown fox jumps over the lazy dog 1\ncatapult here\na bird flies\nfish and chips\nplain line\nCAT upper\ndogdog catcat\n' >cx.txt
check cx_line 0 'cx.txt:the quick brown fox jumps over the lazy dog 1\ncx.txt:catapult here\ncx.txt:a bird flies\ncx.txt:fish and chips\ncx.txt:dogdog catcat\n' 'cat.*|dog|bird|fish' cx.txt
check cx_only 0 'cx.txt:dog\ncx.txt:catapult here\ncx.txt:bird\ncx.txt:fish\ncx.txt:dog\ncx.txt:dog\ncx.txt:catcat\n' -o 'cat.*|dog|bird|fish' cx.txt
check cx_count_matches 0 'cx.txt:7\n' --count-matches 'cat.*|dog|bird|fish' cx.txt
printf 'catapult\n' >p.txt
check pure_first 0 'p.txt:cat\n' -o 'cat|cat.*' p.txt
check complex_first 0 'p.txt:catapult\n' -o 'cat.*|cat' p.txt
printf 'dogx\nxdog\n' >d.txt
check pure_after_fail 0 'd.txt:dog\nd.txt:dog\n' -o 'dog.*zzz|dog' d.txt
check pure_anchor_caret 0 'd.txt:dog\n' -o '^dog|cat.*' d.txt
check pure_anchor_dollar 0 'd.txt:dog\n' -o 'dog$|cat.*' d.txt
printf 'dog\ncatx\nxdog\n' >d2.txt
check pure_group_anchor 0 'd2.txt:dog\nd2.txt:catx\n' -o '^(dog|cat.*)$' d2.txt
printf 'dog cat\ncatdog\n' >w.txt
check pure_word 0 'w.txt:dog\nw.txt:cat\nw.txt:catdog\n' -w -o 'dog|cat.*' w.txt
check pure_exact_flag 0 'd2.txt:dog\nd2.txt:catx\n' -x 'dog|cat.*' d2.txt
printf 'DoG here\n' >i.txt
check pure_icase 0 'i.txt:DoG\n' -i -o 'DOG|cat.*' i.txt
printf 'dogdog\n' >dd.txt
check pure_count_order 0 'dd.txt:2\n' --count-matches 'dog|dogdog.*' dd.txt
check complex_count_order 0 'dd.txt:1\n' --count-matches 'dogdog.*|dog' dd.txt
check pure_replace 0 'dd.txt:[dog][dog]\n' -r '[$0]' 'dog|cat.*zzz' dd.txt

# Prefix interval anchored non-prefix.
printf '1cat\n12cat\n12345cat\ndog\n' >n.txt
check interval_digit 0 'n.txt:12cat\nn.txt:2345cat\nn.txt:dog\n' -o '[0-9]{2,4}cat|dog' n.txt
printf 'cat\nabcdcat\n' >o.txt
check interval_dot 0 'o.txt:cat\no.txt:bcdcat\n' -o '.{0,3}cat|dog' o.txt
printf 'acat\nabcat\nbcat\n' >a.txt
check interval_optional 0 'a.txt:acat\na.txt:abcat\n' -o 'ab?cat|dog' a.txt
printf 'abcat\nacat\n' >g.txt
check interval_group_alt 0 'g.txt:abcat\ng.txt:acat\n' -o '(ab|a)cat|dog' g.txt
printf 'xcat\ncat\n' >b.txt
check interval_word_boundary 0 'b.txt:cat\n' -o '\bcat|dog' b.txt
printf '12cat\nx12cat\n' >c.txt
check interval_caret_digit 0 'c.txt:12cat\n' -o '^\d{2}cat|dog' c.txt
printf 'x.catapult\n' >e.txt
check interval_escaped_dot 0 'e.txt:.catapult\n' -o '\.cat.*|dog' e.txt
printf 'abcat\n' >s.txt
check interval_flag_group 0 's.txt:abcat\n' -o '(?s).{2}cat|dog' s.txt
check interval_noncapture 0 's.txt:abcat\n' -o '(?:ab)cat|dog' s.txt
printf '0123456789ABCDEabcdecatxydog\n' >ord.txt
check interval_ordering 0 'ord.txt:abcdecatxydog\n' -o 'cat|.{10}dog' ord.txt
check interval_ordering_rev 0 'ord.txt:abcdecatxydog\n' -o '.{10}dog|cat' ord.txt
printf 'catdog\n' >tie.txt
check interval_tie_pure 0 'tie.txt:cat\n' -o 'cat|.{3}dog' tie.txt
check interval_tie_complex 0 'tie.txt:catdog\n' -o '.{3}dog|cat' tie.txt
printf '123cat\n' >u.txt
check interval_unbounded_fallback 0 'u.txt:123cat\n' -o '[0-9]+cat|dog' u.txt
printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaacat\n' >cap.txt
check interval_width_cap 0 'cap.txt:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaacat\n' -o '.{0,33}cat|dog' cap.txt
printf '1cat 22cat dog\n' >cm.txt
check interval_count 0 'cm.txt:3\n' --count-matches '[0-9]{1,2}cat|dog' cm.txt
printf 'catcat\n' >ov.txt
check interval_overlap 0 'ov.txt:cat\nov.txt:cat\n' -o '.{0,2}cat|dog' ov.txt
check interval_nomatch 0 'ov.txt:1\n' -c '.{2}cat|dogzzz' ov.txt
printf 'xxcat\ndog\nplain\n' >v.txt
check interval_invert 0 'v.txt:plain\n' -v '.{2}cat|dog' v.txt
check interval_context 0 'v.txt-xxcat\nv.txt:dog\n' -B 1 'dog' v.txt

# Occurrence cache: multi occurrence, overlap, failed hit.
printf 'dogdog catcat\ncat dog cat\ndog cat dog\n' >occ.txt
check occ_only 0 'occ.txt:dog\nocc.txt:dog\nocc.txt:catcat\nocc.txt:cat dog cat\nocc.txt:dog\nocc.txt:cat dog\n' -o 'cat.*|dog' occ.txt
check occ_count 0 'occ.txt:6\n' --count-matches 'cat.*|dog' occ.txt
printf 'catdog\n' >fh.txt
check occ_failed_hit_inside 0 'fh.txt:atdog\n' -o 'cat.*zzz|atdog|dog' fh.txt
printf 'dog dog dog dog dog\n' >many.txt
check occ_many_count 0 'many.txt:5\n' --count-matches 'cat.*|dog' many.txt

# Parallel identity: interval + pure, worker cache reset.
mkdir -p manyd
i=1
while [ "$i" -le 40 ]; do
    printf 'plain line\n12cat dog %s\ndogdog cat %s\n' "$i" "$i" >"manyd/f$i.txt"
    i=$((i + 1))
done
"$PRG" -j 1 -o '[0-9]{1,2}cat|dog' manyd >j1.out 2>j1.err; a=$?
"$PRG" -o '[0-9]{1,2}cat|dog' manyd >auto.out 2>auto.err; b=$?
"$PRG" -j 4 --count-matches 'cat.*|dog' manyd >j4.out 2>j4.err; c=$?
"$PRG" -j 1 --count-matches 'cat.*|dog' manyd >j1c.out 2>j1c.err; d=$?
if [ "$a" -eq 0 ] && [ "$b" -eq 0 ] && [ "$c" -eq 0 ] && [ "$d" -eq 0 ] && cmp -s j1.out auto.out && cmp -s j1c.out j4.out; then
    echo "PASS verify_step26/parallel_identity"; pass=$((pass + 1))
else
    echo "FAIL verify_step26/parallel_identity: j1=$a auto=$b j4=$c j1c=$d"
    fail=$((fail + 1))
fi

total=$((pass + fail))
echo "VERIFY STEP26 $pass/$total"
[ "$fail" -eq 0 ]
