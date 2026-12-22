#!/bin/sh
# verify_unicode.sh -- Step 6 Unicode case-folding verification.
#
# Pins -i folding beyond Latin-1 for the four scripts Step 6 wires
# in: Greek (incl. final sigma and tonos), Cyrillic (incl. Ё/ё),
# Armenian (Ա-Ֆ <-> ա-ֆ) and fullwidth Latin (Ａ-Ｚ <-> ａ-ｚ),
# as fixed strings (-i -F) and as regexes (classes, anchors,
# alternation, inline (?i)). Case-sensitive controls and
# lookalike negatives (Greek α vs Cyrillic а, fullwidth vs ASCII)
# pin that folding does not overreach. Expected stdout is
# hardcoded per case (cross-checked against upstream rg); no rg
# is needed at run time.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/verify_unicode.sh
#   sh scripts/verify_unicode.sh [/path/to/pirbaba-ripgrep]
#
# PRG defaults to ./pirbaba-ripgrep (caller's cwd, resolved
# before cd-ing into the temp corpus); a bare name uses PATH.
# Output contract: file matches print "path:text"
# ("path:lineno:text" with -n, "path:count" with -c); exit
# 0 match / 1 no match; stderr must stay empty on both.
# RIPGREP_CONFIG_PATH is unset so a caller's config cannot
# change what is measured.
#
# Exit status: 0 = all cases passed, 1 = any case failed or
# binary missing/not executable, 2 = usage error. Last line is
# always:  VERIFY UNICODE <passed>/<total>

set -u
unset RIPGREP_CONFIG_PATH

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_unicode.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "verify_unicode: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/verify_unicode.sh [PRG]" >&2
    exit 2
fi
[ "$#" -eq 1 ] && PRG=$1
[ -z "${PRG:-}" ] && PRG=./pirbaba-ripgrep
case "$PRG" in
    /*) ;;                       # absolute: keep as is
    */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
    *) ;;                        # bare name: PATH lookup
esac
case "$PRG" in
    */*)
        if [ ! -f "$PRG" ] || [ ! -x "$PRG" ]; then
            echo "FAIL verify_unicode: PRG binary not executable: $PRG" >&2
            echo "VERIFY UNICODE 0/1"
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL verify_unicode: PRG binary not found: $PRG" >&2
            echo "VERIFY UNICODE 0/1"
            exit 1
        fi
        ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/pirbaba-ripgrep-unicode.XXXXXX") || {
    echo "FAIL verify_unicode: cannot create temp dir" >&2
    echo "VERIFY UNICODE 0/1"
    exit 1
}
tmp=$(CDPATH= cd -- "$tmp" && pwd) || {
    echo "FAIL verify_unicode: cannot resolve temp dir: $tmp" >&2
    echo "VERIFY UNICODE 0/1"
    exit 1
}
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Corpus: one word per line, grouped by script. Line 28 is
# Cyrillic а (U+0430), line 29 Greek α (U+03B1) -- lookalikes
# that must never fold into each other.
cat >"$tmp/u.txt" <<'EOF'
ΑΛΦΑ
αλφα
Αλφα
ΟΔΟΣ
οδος
οδοσ
ΏΜΕΓΑ
ώμεγα
ПРИВЕТ
привет
Привет
ЁЛКА
ёлка
ՀԱՅԱՍՏԱՆ
հայաստան
Հայաստան
ԱԲԳ
աբգ
Ֆ
ֆ
ＨＥＬＬＯ
ｈｅｌｌｏ
Ｈｅｌｌｏ
Ａ１２３
ａ１２３
HELLO
hello
а
α
ĀBOLS
ābols
ŒUVRE
œuvre
Ÿ
ÿ
ſecret
secret
Ḁ
ḁ
ҐҐ
ґґ
ᲐᲑᲒ
აბგ
ႠႡႢ
ⴀⴁⴂ
ꭰꭱ
ᎠᎡ
µ
K
EOF
if [ ! -s "$tmp/u.txt" ]; then
    echo "FAIL verify_unicode: corpus fixture missing/empty" >&2
    echo "VERIFY UNICODE 0/1"
    exit 1
fi
# Step 11: --no-unicode byte-mode corpus (e-acute = 2 byte) and
# grapheme preview corpus (octal escapes, no normalisation risk).
printf '%s\n' 'écat' 'caté' 'é' 'aé b' 'éé' 'xéy' >"$tmp/nb.txt"
printf 'aé b\n' >"$tmp/nb2.txt"
printf '\145\314\201\145\314\201\145\314\201\040needlecomb\n' >"$tmp/g.txt"
printf '\360\237\221\250\342\200\215\360\237\221\251\342\200\215\360\237\221\247\040needlezwj\n' >>"$tmp/g.txt"
printf '\360\237\207\247\360\237\207\251\040needleflag\n' >>"$tmp/g.txt"
printf '\360\237\221\213\360\237\217\275\040needleskin\n' >>"$tmp/g.txt"
printf '\061\357\270\217\342\203\243\040needlekey\n' >>"$tmp/g.txt"
printf '\360\237\207\246\360\237\207\247\360\237\207\250\040needleri\n' >>"$tmp/g.txt"

cd "$tmp" || {
    echo "FAIL verify_unicode: cannot cd to temp corpus: $tmp" >&2
    echo "VERIFY UNICODE 0/1"
    exit 1
}

pass=0
fail=0

# check <name> <want-exit> <expected-stdout> <args...>
# Expected stdout uses \n escapes; compared byte-exact, and
# stderr must be empty (a warning is a divergence).
check() {
    _name=$1
    _want=$2
    _exp=$3
    shift 3
    printf '%b' "$_exp" >"$tmp/exp"
    "$PRG" "$@" >"$tmp/out" 2>"$tmp/err" </dev/null
    _code=$?
    if [ "$_code" -eq "$_want" ] && [ ! -s "$tmp/err" ] && cmp -s "$tmp/exp" "$tmp/out"; then
        echo "PASS verify_unicode/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL verify_unicode/$_name: exit $_code, expected $_want"
        echo "--- expected stdout ---"
        cat "$tmp/exp"
        echo "--- actual stdout ---"
        cat "$tmp/out"
        echo "--- actual stderr ---"
        cat "$tmp/err"
        echo "--- end ---"
        fail=$((fail + 1))
    fi
}

# --- Greek: -i -F -----------------------------------------------------
check greek_fixed_lower 0 \
    'u.txt:ΑΛΦΑ\nu.txt:αλφα\nu.txt:Αλφα\n' -i -F 'αλφα' u.txt
check greek_fixed_upper 0 \
    'u.txt:ΑΛΦΑ\nu.txt:αλφα\nu.txt:Αλφα\n' -i -F 'ΑΛΦΑ' u.txt
# Σ/σ/ς are one letter under folding, whichever form the pattern uses.
check greek_fixed_sigma_medial 0 \
    'u.txt:ΟΔΟΣ\nu.txt:οδος\nu.txt:οδοσ\n' -i -F 'οδοσ' u.txt
check greek_fixed_sigma_final 0 \
    'u.txt:ΟΔΟΣ\nu.txt:οδος\nu.txt:οδοσ\n' -i -F 'οδος' u.txt
check greek_fixed_tonos 0 \
    'u.txt:ΏΜΕΓΑ\nu.txt:ώμεγα\n' -i -F 'ώμεγα' u.txt
# Tonos position matters: ωμέγα is a different word, no match.
check greek_fixed_tonos_no_match 1 '' -i -F 'ωμέγα' u.txt

# --- Cyrillic: -i -F --------------------------------------------------
check cyrillic_fixed_lower 0 \
    'u.txt:ПРИВЕТ\nu.txt:привет\nu.txt:Привет\n' -i -F 'привет' u.txt
check cyrillic_fixed_upper 0 \
    'u.txt:ПРИВЕТ\nu.txt:привет\nu.txt:Привет\n' -i -F 'ПРИВЕТ' u.txt
check cyrillic_fixed_yo 0 \
    'u.txt:ЁЛКА\nu.txt:ёлка\n' -i -F 'ёлка' u.txt

# --- Armenian: -i -F --------------------------------------------------
check armenian_fixed_lower 0 \
    'u.txt:ՀԱՅԱՍՏԱՆ\nu.txt:հայաստան\nu.txt:Հայաստան\n' \
    -i -F 'հայաստան' u.txt
check armenian_fixed_upper 0 \
    'u.txt:ՀԱՅԱՍՏԱՆ\nu.txt:հայաստան\nu.txt:Հայաստան\n' \
    -i -F 'ՀԱՅԱՍՏԱՆ' u.txt
# Range boundary: Ֆ (U+0556) <-> ֆ (U+0586), the last pair.
check armenian_fixed_boundary 0 \
    'u.txt:Ֆ\nu.txt:ֆ\n' -i -F 'ֆ' u.txt

# --- Fullwidth: -i -F -------------------------------------------------
# Fullwidth folds within itself only: ASCII HELLO/hello never match.
check fullwidth_fixed_lower 0 \
    'u.txt:ＨＥＬＬＯ\nu.txt:ｈｅｌｌｏ\nu.txt:Ｈｅｌｌｏ\n' \
    -i -F 'ｈｅｌｌｏ' u.txt
check fullwidth_fixed_upper 0 \
    'u.txt:ＨＥＬＬＯ\nu.txt:ｈｅｌｌｏ\nu.txt:Ｈｅｌｌｏ\n' \
    -i -F 'ＨＥＬＬＯ' u.txt
check fullwidth_fixed_digits 0 \
    'u.txt:Ａ１２３\nu.txt:ａ１２３\n' -i -F 'ａ１２３' u.txt

# --- Lookalikes and case-sensitive controls ---------------------------
# Greek α matches Α/α lines only, never Cyrillic а (line 28).
check lookalike_greek_alpha 0 \
    'u.txt:ΑΛΦΑ\nu.txt:αλφα\nu.txt:Αλφα\nu.txt:ΏΜΕΓΑ\nu.txt:ώμεγα\nu.txt:α\n' \
    -i -F 'α' u.txt
# Cyrillic а matches А/а lines only, never Greek α (line 29)
# or Armenian Ա/ա.
check lookalike_cyrillic_a 0 \
    'u.txt:ЁЛКА\nu.txt:ёлка\nu.txt:а\n' -i -F 'а' u.txt
check sensitive_greek_upper 0 \
    'u.txt:ΑΛΦΑ\n' -F 'ΑΛΦΑ' u.txt
check sensitive_armenian_lower 0 \
    'u.txt:հայաստան\n' -F 'հայաստան' u.txt
check sensitive_fullwidth_lower 0 \
    'u.txt:ｈｅｌｌｏ\n' -F 'ｈｅｌｌｏ' u.txt

# --- Regex: -i classes, anchors, alternation, (?i) --------------------
check greek_regex_class 0 \
    'u.txt:ΑΛΦΑ\nu.txt:αλφα\nu.txt:Αλφα\n' -i 'αλφ[α-ω]$' u.txt
# [Α-Ω] under -i also matches α-ω; tonos Ώ/ώ sit outside the
# range, so ΏΜΕΓΑ/ώμεγα are excluded.
check greek_regex_range 0 \
    'u.txt:ΑΛΦΑ\nu.txt:αλφα\nu.txt:Αλφα\nu.txt:ΟΔΟΣ\nu.txt:οδος\nu.txt:οδοσ\nu.txt:α\nu.txt:µ\n' \
    -i '^[Α-Ω]+$' u.txt
check cyrillic_regex_class 0 \
    'u.txt:ПРИВЕТ\nu.txt:привет\nu.txt:Привет\n' -i '^прив[её]т$' u.txt
check cyrillic_regex_alternation 0 \
    'u.txt:ПРИВЕТ\nu.txt:привет\nu.txt:Привет\nu.txt:ЁЛКА\nu.txt:ёлка\n' \
    -i '^(привет|ёлка)$' u.txt
check armenian_regex_range 0 \
    'u.txt:ՀԱՅԱՍՏԱՆ\nu.txt:հայաստան\nu.txt:Հայաստան\nu.txt:ԱԲԳ\nu.txt:աբգ\nu.txt:Ֆ\nu.txt:ֆ\n' \
    -i '^[Ա-Ֆ]+$' u.txt
# [Ａ-Ｚ] under -i matches ａ-ｚ, not ASCII A-Z or fullwidth digits.
check fullwidth_regex_range 0 \
    'u.txt:ＨＥＬＬＯ\nu.txt:ｈｅｌｌｏ\nu.txt:Ｈｅｌｌｏ\n' \
    -i '^[Ａ-Ｚ]+$' u.txt
check armenian_regex_inline_i 0 \
    'u.txt:ՀԱՅԱՍՏԱՆ\nu.txt:հայաստան\nu.txt:Հայաստան\n' \
    '(?i)^հայաստան$' u.txt
check fullwidth_regex_inline_i 0 \
    'u.txt:ＨＥＬＬＯ\nu.txt:ｈｅｌｌｏ\nu.txt:Ｈｅｌｌｏ\n' \
    '(?i)^ｈｅｌｌｏ$' u.txt
# Without -i, [α-ω] is lowercase-only (Αλφα and ώμεγα excluded).
check greek_regex_sensitive_range 0 \
    'u.txt:αλφα\nu.txt:οδος\nu.txt:οδοσ\nu.txt:α\n' '^[α-ω]+$' u.txt
check greek_regex_no_match 1 '' -i '^ω+$' u.txt

# --- Counts and line numbers ------------------------------------------
check count_greek_fixed 0 'u.txt:3\n' -c -i -F 'αλφα' u.txt
check count_armenian_regex 0 'u.txt:7\n' -c -i '^[Ա-Ֆ]+$' u.txt
check count_fullwidth_regex 0 'u.txt:3\n' -c -i '^[Ａ-Ｚ]+$' u.txt
# Zero counts are suppressed (no --include-zero), exit still 1.
check count_no_match 1 '' -c -i -F 'ωμέγα' u.txt
check line_numbers_cyrillic_yo 0 \
    'u.txt:12:ЁЛКА\nu.txt:13:ёлка\n' -n -i -F 'ёлка' u.txt

# --- Step 11 folding expansion: Latin Ext, Cyrillic Ext, Georgian,
# Cherokee, long s / Kelvin / micro (all -i -F line selection) ---
check fold_latin_ext_a 0 'u.txt:ĀBOLS\nu.txt:ābols\n' -i -F 'ābols' u.txt
check fold_latin_oe 0 'u.txt:ŒUVRE\nu.txt:œuvre\n' -i -F 'œuvre' u.txt
check fold_latin_y_diaeresis 0 'u.txt:Ÿ\nu.txt:ÿ\n' -i -F 'ÿ' u.txt
check fold_long_s 0 'u.txt:ſecret\nu.txt:secret\n' -i -F 'secret' u.txt
check fold_kelvin 0 'u.txt:K\n' -i -F 'k' u.txt
check fold_latin_ext_add 0 'u.txt:Ḁ\nu.txt:ḁ\n' -i -F 'ḁ' u.txt
check fold_cyrillic_ghe 0 'u.txt:ҐҐ\nu.txt:ґґ\n' -i -F 'ґґ' u.txt
# Mtavruli folds to Mkhit'; Asomtavruli does NOT (it folds to
# Nuskhuri), so the Asomtavruli line is absent here.
check fold_georgian_mtavruli 0 'u.txt:ᲐᲑᲒ\nu.txt:აბგ\n' -i -F 'აბგ' u.txt
check fold_georgian_asomtavruli 0 'u.txt:ႠႡႢ\nu.txt:ⴀⴁⴂ\n' -i -F 'ⴀⴁⴂ' u.txt
check fold_cherokee 0 'u.txt:ꭰꭱ\nu.txt:ᎠᎡ\n' -i -F 'ꭰꭱ' u.txt
check fold_micro_mu 0 'u.txt:ΏΜΕΓΑ\nu.txt:ώμεγα\nu.txt:µ\n' -i -F 'μ' u.txt

# --- Step 11 --no-unicode: builtin \w/\W/\b byte mode ---
# Default builtin subset: every byte >=128 is word, so no boundary
# next to e-acute; byte mode: those bytes are non-word.
check nouni_boundary_default 1 '' '\bcat\b' nb.txt
check nouni_boundary_byte 0 'nb.txt:écat\nnb.txt:caté\n' --no-unicode '\bcat\b' nb.txt
check nouni_inline_u 0 'nb.txt:écat\nnb.txt:caté\n' '(?-u)\bcat\b' nb.txt
check nouni_word_anchor_default 0 'nb.txt:écat\nnb.txt:caté\nnb.txt:é\nnb.txt:éé\nnb.txt:xéy\n' '^\w+$' nb.txt
check nouni_word_anchor_byte 1 '' --no-unicode '^\w+$' nb.txt
check nouni_nonword_default 0 'nb.txt:aé b\n' '\W' nb.txt
check nouni_nonword_byte 0 'nb.txt:écat\nnb.txt:caté\nnb.txt:é\nnb.txt:aé b\nnb.txt:éé\nnb.txt:xéy\n' --no-unicode '\W' nb.txt
check nouni_posix_word_byte 1 '' --no-unicode '^[[:word:]]+$' nb.txt
check nouni_word_flag_byte 0 'nb.txt:écat\nnb.txt:caté\n' --no-unicode -w cat nb.txt
check nouni_only_default 0 'nb2.txt:aé\nnb2.txt:b\n' -o '\w+' nb2.txt
check nouni_only_byte 0 'nb2.txt:a\nnb2.txt:b\n' --no-unicode -o '\w+' nb2.txt
# --unicode after --no-unicode restores the subset behaviour.
check nouni_unicode_restores 1 '' --no-unicode --unicode '\bcat\b' nb.txt

# --- Step 11 grapheme-aware max-columns preview (subset) ---
check grapheme_combining 0 'g.txt:\145\314\201\145\314\201\145\314\201\040 [... omitted end of long line]\n' -M4 --max-columns-preview needlecomb g.txt
check grapheme_zwj 0 'g.txt:\360\237\221\250\342\200\215\360\237\221\251\342\200\215\360\237\221\247\040 [... omitted end of long line]\n' -M2 --max-columns-preview needlezwj g.txt
check grapheme_flag_ri_pair 0 'g.txt:\360\237\207\247\360\237\207\251\040 [... omitted end of long line]\n' -M2 --max-columns-preview needleflag g.txt
check grapheme_skin_tone 0 'g.txt:\360\237\221\213\360\237\217\275\040 [... omitted end of long line]\n' -M2 --max-columns-preview needleskin g.txt
check grapheme_keycap 0 'g.txt:\061\357\270\217\342\203\243\040 [... omitted end of long line]\n' -M2 --max-columns-preview needlekey g.txt
# Three regional indicators = pair + single = 2 graphemes.
check grapheme_ri_triple 0 'g.txt:\360\237\207\246\360\237\207\247\360\237\207\250 [... omitted end of long line]\n' -M2 --max-columns-preview needleri g.txt

total=$((pass + fail))
echo "VERIFY UNICODE $pass/$total"
[ "$fail" -eq 0 ] || exit 1
exit 0
