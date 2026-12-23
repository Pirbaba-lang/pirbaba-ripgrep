#!/bin/sh
# verify_step23.sh -- Step 23 gate: alternation required-literal
# prefilter, span first-set skip, SWAR 32B first-set unroll.
set -u
unset RIPGREP_CONFIG_PATH
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in /*) ;; */*) PRG="$(pwd)/$PRG" ;; *) ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-step23.XXXXXX") || { echo "VERIFY STEP23 0/1"; exit 1; }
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
        echo "PASS verify_step23/$_name"; pass=$((pass + 1))
    else
        echo "FAIL verify_step23/$_name: exit $_code (want $_want)"
        echo "--- expected ---"; cat "$tmp/exp"
        echo "--- actual ---"; cat "$tmp/out"; cat "$tmp/err"
        fail=$((fail + 1))
    fi
}
check version 0 'pirbaba-ripgrep 0.27.0 (Step 27)\n' --version

printf 'the cat sat\nhot dog stand\nbird flies\nfish swim\nconcatenate\ndogcat\nnothing here\nCAT upper\na.c literal\nabc\n' >alt.txt
check alt_basic 0 'alt.txt:the cat sat\nalt.txt:hot dog stand\nalt.txt:bird flies\nalt.txt:fish swim\nalt.txt:concatenate\nalt.txt:dogcat\n' 'cat|dog|bird|fish' alt.txt
check alt_count 0 'alt.txt:6\n' -c 'cat|dog|bird|fish' alt.txt
check alt_count_matches 0 'alt.txt:7\n' --count-matches 'cat|dog|bird|fish' alt.txt
check alt_only 0 'alt.txt:cat\nalt.txt:dog\nalt.txt:cat\nalt.txt:dog\nalt.txt:cat\n' -o 'cat|dog' alt.txt
check alt_nomatch 1 '' -c 'qqq|www|zzz' alt.txt
check alt_word 0 'alt.txt:the cat sat\nalt.txt:hot dog stand\n' -w 'cat|dog' alt.txt
printf 'cat\ndog\ncats\n' >exact.txt
check alt_exact_line 0 'exact.txt:cat\nexact.txt:dog\n' -x 'cat|dog' exact.txt
check alt_invert 0 'alt.txt:bird flies\nalt.txt:fish swim\nalt.txt:nothing here\nalt.txt:CAT upper\nalt.txt:a.c literal\nalt.txt:abc\n' -v 'cat|dog' alt.txt
check alt_icase 0 'alt.txt:5\n' -i -c 'CAT|DOG' alt.txt
printf 'cat nap\ngold fish\nfish cat\n' >anchor.txt
check alt_anchors 0 'anchor.txt:cat nap\nanchor.txt:gold fish\n' '^cat|fish$' anchor.txt
check alt_wrapper 0 'alt.txt:4\n' -c '(?:cat|dog)' alt.txt
check alt_group_branches 0 'alt.txt:4\n' -c '(cat)|(dog)' alt.txt
check alt_escaped 0 'alt.txt:a.c literal\nalt.txt:abc\n' 'a\.c|abc' alt.txt
check alt_complex_fallback 0 'alt.txt:4\n' -c 'cat.*|dog' alt.txt
check alt_empty_branch 0 'alt.txt:10\n' -c 'cat|' alt.txt
printf 'cats\ncat\n' >cats.txt
check alt_substring_count 0 'cats.txt:2\n' -c 'cat|cats' cats.txt
check alt_substring_only 0 'cats.txt:cat\ncats.txt:cat\n' -o 'cat|cats' cats.txt
check alt_multi_e 0 'alt.txt:4\n' -c -e cat -e dog alt.txt
check alt_multi_fixed 0 'alt.txt:4\n' -F -c -e cat -e dog alt.txt
check alt_pcre2 0 'alt.txt:4\n' -P -c 'cat|dog' alt.txt
check alt_context 0 'alt.txt-hot dog stand\nalt.txt:bird flies\nalt.txt-fish swim\n' -B 1 -A 1 bird alt.txt
check alt_max_count 0 'alt.txt:the cat sat\nalt.txt:hot dog stand\n' -m 2 'cat|dog|bird|fish' alt.txt
check alt_quiet_match 0 '' -q 'cat|dog' alt.txt
check alt_quiet_nomatch 1 '' -q 'qqq|www' alt.txt

# Long lines: alt hit at end, absent branch cache, span skip.
awk 'BEGIN { for (i = 0; i < 500; i++) printf "xxxxxxxxxx "; print "dog end";
             for (i = 0; i < 500; i++) printf "yyyyyyyyyy "; print "plain end" }' >long.txt
check alt_long_count 0 'long.txt:1\n' -c 'cat|dog|bird|fish' long.txt
check alt_long_nomatch 1 '' -c 'qqq|www|zzz' long.txt
check span_class_only 0 'alt.txt:cat\nalt.txt:cat\nalt.txt:cat\n' -o '[cd]a[gt]' alt.txt
check alt_smartcase 0 'alt.txt:5\n' -S -c 'cat|dog' alt.txt
check alt_smartcase_upper 0 'alt.txt:2\n' -S -c 'Cat|dog' alt.txt
check alt_nullable_fallback 0 'alt.txt:10\n' -c '(?:cat|dog)?' alt.txt
check alt_nine_branches 1 '' -c 'aa|bb|cc|dd|ee|ff|gg|hh|ii' alt.txt
printf 'xcat at\n' >prio.txt
check alt_span_priority 0 'prio.txt:cat\nprio.txt:at\n' -o 'at|cat' prio.txt
check alt_span_longer_first 0 'cats.txt:cats\ncats.txt:cat\n' -o 'cats|cat' cats.txt
printf 'cat\r\ndog\r\nplain\r\n' >cr.txt
check alt_crlf_cr_branch 0 'cr.txt:1\n' --crlf -c "$(printf 'cat\r|dog')" cr.txt
check alt_passthru_nomatch 1 'alt.txt-the cat sat\nalt.txt-hot dog stand\nalt.txt-bird flies\nalt.txt-fish swim\nalt.txt-concatenate\nalt.txt-dogcat\nalt.txt-nothing here\nalt.txt-CAT upper\nalt.txt-a.c literal\nalt.txt-abc\n' --passthru 'qqq|www' alt.txt
printf 'a1 b22 c333\n' >num.txt
check span_digit_only 0 'num.txt:1\nnum.txt:22\nnum.txt:333\n' -o '[0-9]+' num.txt
check span_digit_count 0 'num.txt:3\n' --count-matches '[0-9]+' num.txt

# Parallel identity on alt pattern.
mkdir -p many
i=1
while [ "$i" -le 40 ]; do
    printf 'plain line\ncat %s\ndog %s\n' "$i" "$i" >"many/f$i.txt"
    i=$((i + 1))
done
"$PRG" -j 1 'cat|dog|bird|fish' many >j1.out 2>j1.err; a=$?
"$PRG" 'cat|dog|bird|fish' many >auto.out 2>auto.err; b=$?
"$PRG" -j 4 'cat|dog|bird|fish' many >j4.out 2>j4.err; c=$?
if [ "$a" -eq 0 ] && [ "$b" -eq 0 ] && [ "$c" -eq 0 ] && cmp -s j1.out auto.out && cmp -s j1.out j4.out && [ "$(wc -l <j1.out)" -eq 80 ]; then
    echo "PASS verify_step23/alt_parallel_identity"; pass=$((pass + 1))
else
    echo "FAIL verify_step23/alt_parallel_identity: j1=$a auto=$b j4=$c"; fail=$((fail + 1))
fi

total=$((pass + fail))
echo "VERIFY STEP23 $pass/$total"
[ "$fail" -eq 0 ]
