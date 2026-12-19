#!/bin/sh
# 32_line_regexp: -x selects only lines that match the pattern in
# full ("path:text"); the pattern is still a regex, anchored at
# both ends of the line. Substring, prefixed, suffixed, padded
# and case-variant lines must not match.
# Env: PRG = path to pirbaba-ripgrep binary; run from repo root.
# Exit 0 when at least one line is selected, 1 when none is, 2 on error.

CASE=32_line_regexp
PRG=${PRG:-./pirbaba-ripgrep}
fail=0

tmp=$(mktemp -d) || { echo "FAIL $CASE: cannot create temp dir"; exit 1; }
trap 'rm -rf "$tmp"' EXIT INT TERM

# check <desc> <want-exit> <args...>; expected stdout arrives on stdin (heredoc).
check() {
    desc=$1
    want_code=$2
    shift 2
    cat >"$tmp/want"
    "$PRG" "$@" >"$tmp/got" 2>"$tmp/err" </dev/null
    code=$?
    if [ "$code" -ne "$want_code" ] || ! cmp -s "$tmp/want" "$tmp/got"; then
        fail=1
        echo "FAIL $CASE: $desc"
        echo "  want exit $want_code, got exit $code"
        echo "  --- expected stdout ---"
        cat "$tmp/want"
        echo "  --- actual stdout ---"
        cat "$tmp/got"
        echo "  --- actual stderr ---"
        cat "$tmp/err"
        echo "  --- end ---"
    fi
}

# Mixed file: only lines 1 and 12 are exactly "hello". Lines with
# extra words, affixes, leading/trailing space, punctuation, an
# empty line and case variants are all rejected; both exact
# duplicates are kept, in order.
printf '%s\n' \
    'hello' \
    'hello world' \
    'say hello' \
    'helloworld' \
    ' hello' \
    'hello ' \
    'Hello' \
    'HELLO' \
    '' \
    'hell' \
    'helloo' \
    'hello' \
    'hello.' \
    '.hello' \
    'hellohello' \
    >"$tmp/mixed.txt"
check "line regexp hello" 0 -x hello "$tmp/mixed.txt" <<EOF
$tmp/mixed.txt:hello
$tmp/mixed.txt:hello
EOF

# Same search with -n: path:line:text, lines 1 and 12 only.
check "line regexp hello -n" 0 -x -n hello "$tmp/mixed.txt" <<EOF
$tmp/mixed.txt:1:hello
$tmp/mixed.txt:12:hello
EOF

# Count of whole-line matches: 2, versus 11 lines containing
# "hello" as a plain substring.
check "line regexp hello -c" 0 -x -c hello "$tmp/mixed.txt" <<EOF
$tmp/mixed.txt:2
EOF

check "substring hello -c" 0 -c hello "$tmp/mixed.txt" <<EOF
$tmp/mixed.txt:11
EOF

# A pattern containing a space matches that whole line exactly,
# not the bare word and not longer lines containing the phrase.
printf '%s\n' \
    'hello' \
    'hello world' \
    'say hello world' \
    'hello world again' \
    >"$tmp/phrase.txt"
check "line regexp phrase" 0 -x 'hello world' "$tmp/phrase.txt" <<EOF
$tmp/phrase.txt:hello world
EOF

# The pattern is a regex anchored at both ends: 'h.*o' matches
# whole lines starting with h and ending with o (hello, helloo,
# hellohello), not lines merely containing such a span.
check "line regexp regex" 0 -x 'h.*o' "$tmp/mixed.txt" <<EOF
$tmp/mixed.txt:hello
$tmp/mixed.txt:helloo
$tmp/mixed.txt:hello
$tmp/mixed.txt:hellohello
EOF

# "hello" present only as a substring: nothing selected,
# empty stdout, exit 1.
printf '%s\n' \
    'hello world' \
    'say hello' \
    'helloworld' \
    >"$tmp/substring_only.txt"
check "line regexp substring only" 1 -x hello "$tmp/substring_only.txt" <<'EOF'
EOF

# No match at all: empty stdout, exit 1.
printf '%s\n' \
    'alpha' \
    'beta' \
    >"$tmp/no_match.txt"
check "line regexp no match" 1 -x hello "$tmp/no_match.txt" <<'EOF'
EOF

# Empty file: nothing selected, empty stdout, exit 1.
: >"$tmp/empty.txt"
check "line regexp empty file" 1 -x hello "$tmp/empty.txt" <<'EOF'
EOF

if [ "$fail" -eq 0 ]; then
    echo "PASS $CASE"
    exit 0
fi
echo "FAIL $CASE"
exit 1
