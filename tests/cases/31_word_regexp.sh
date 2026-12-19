#!/bin/sh
# 31_word_regexp.sh - pirbaba-ripgrep Step 2 test case
# Run from the repo root with PRG set to the pirbaba-ripgrep binary.
# -w restricts matches to whole words: the match must not be
# immediately preceded or followed by a word character
# ([A-Za-z0-9_]). Start/end of line and any non-word character
# (space, punctuation, quotes, apostrophe, hyphen) count as word
# boundaries; letters, digits and underscore do not.
# Output format: path:text without -n, path:line:text with -n,
# path:count with -c.
# Exit codes: 0 = match, 1 = no match, 2 = error.
#
# Fixture: tests/corpus/words.txt
#   Whole-word "cat" lines: 1, 4, 5, 9, 16, 17, 18, 19, 25, 27,
#   31, 32, 33, 34, 35, 36, 37 (17 lines).
#   Substring-only lines that must NOT match include concatenate,
#   scatter, catapult, wildcat, cat_cat, cat123, 123cat,
#   caterpillar, education, cats, scat, catcat, _cat_, cat_,
#   _cat, concatenatecat and catconcatenate.
#   CAT and Cat must not match either: -w stays case-sensitive.

CASE="31_word_regexp"

if [ -z "${PRG:-}" ]; then
    echo "FAIL $CASE: PRG is not set"
    exit 1
fi

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM

fail=0

# check <name> <expected-exit> <args...>  with expected stdout on stdin (heredoc)
check() {
    name=$1
    want_code=$2
    shift 2
    cat > "$tmp/expected"
    "$PRG" "$@" > "$tmp/actual" 2> "$tmp/stderr" < /dev/null
    code=$?
    if [ "$code" -ne "$want_code" ]; then
        echo "FAIL $CASE/$name: exit $code, want $want_code (args: $*)"
        fail=1
        return
    fi
    if ! cmp -s "$tmp/expected" "$tmp/actual"; then
        echo "FAIL $CASE/$name: stdout differs (args: $*)"
        echo "--- expected ---"
        cat "$tmp/expected"
        echo "--- actual ---"
        cat "$tmp/actual"
        echo "--- stderr ---"
        cat "$tmp/stderr"
        fail=1
        return
    fi
    echo "ok $CASE/$name"
}

# Whole-word matches only: bare word, word bounded by spaces,
# punctuation, parentheses, quotes, apostrophe and hyphen all
# match; every embedded/affixed form is excluded. A line with
# several whole-word matches (cat cat cat, cat-cat) prints once.
check word_cat 0 -w cat tests/corpus/words.txt <<'EOF'
tests/corpus/words.txt:cat
tests/corpus/words.txt:cat.
tests/corpus/words.txt:a cat sat
tests/corpus/words.txt:cat-cat
tests/corpus/words.txt:the cat, the dog
tests/corpus/words.txt:(cat)
tests/corpus/words.txt:"cat"
tests/corpus/words.txt:cat's toy
tests/corpus/words.txt:cat concatenate scatter
tests/corpus/words.txt:bird cat fish
tests/corpus/words.txt:cat!
tests/corpus/words.txt:cat?
tests/corpus/words.txt:cat:
tests/corpus/words.txt:cat;
tests/corpus/words.txt:cat,
tests/corpus/words.txt:.cat.
tests/corpus/words.txt:cat cat cat
EOF

# Same search with -n: path:line:text, same 17 lines.
check word_cat_n 0 -w -n cat tests/corpus/words.txt <<'EOF'
tests/corpus/words.txt:1:cat
tests/corpus/words.txt:4:cat.
tests/corpus/words.txt:5:a cat sat
tests/corpus/words.txt:9:cat-cat
tests/corpus/words.txt:16:the cat, the dog
tests/corpus/words.txt:17:(cat)
tests/corpus/words.txt:18:"cat"
tests/corpus/words.txt:19:cat's toy
tests/corpus/words.txt:25:cat concatenate scatter
tests/corpus/words.txt:27:bird cat fish
tests/corpus/words.txt:31:cat!
tests/corpus/words.txt:32:cat?
tests/corpus/words.txt:33:cat:
tests/corpus/words.txt:34:cat;
tests/corpus/words.txt:35:cat,
tests/corpus/words.txt:36:.cat.
tests/corpus/words.txt:37:cat cat cat
EOF

# Count of whole-word matching lines: 17, versus 36 lines that
# contain "cat" as a plain substring.
check word_cat_c 0 -w -c cat tests/corpus/words.txt <<'EOF'
tests/corpus/words.txt:17
EOF

check substring_cat_c 0 -c cat tests/corpus/words.txt <<'EOF'
tests/corpus/words.txt:36
EOF

# Case-sensitive: -w CAT matches only the uppercase whole word,
# not cat or Cat.
check word_cat_upper 0 -w CAT tests/corpus/words.txt <<'EOF'
tests/corpus/words.txt:CAT
EOF

# "ca" occurs only inside larger words, never as a whole word:
# empty stdout, exit 1.
check word_substring_only 1 -w ca tests/corpus/words.txt <<'EOF'
EOF

# No match at all: empty stdout, exit 1.
check word_no_match 1 -w zzz_no_such_word tests/corpus/words.txt <<'EOF'
EOF

if [ "$fail" -ne 0 ]; then
    echo "FAIL $CASE"
    exit 1
fi

echo "PASS $CASE"
exit 0
