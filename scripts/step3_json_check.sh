#!/bin/sh
# step3_json_check.sh -- Step 3 gate: validate the structure of
# `pirbaba-ripgrep --json` output against the `rg --json` schema,
# and, when a reference rg is available, diff the two event
# streams after normalising run-dependent values (sorted, so
# per-file block order is not compared).
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/step3_json_check.sh
#   sh scripts/step3_json_check.sh [/path/to/pirbaba-ripgrep]
#
# Env:
#   PRG      pirbaba-ripgrep binary (default: ./pirbaba-ripgrep
#            in the repo root; a positional argument overrides it)
#   RG       reference ripgrep binary (default: rg, from PATH)
#
# Validation is awk/grep structural checks, not a JSON parser
# (no Python in Pirbaba repos): the schema below is the target,
# and the checks pin envelope/order, required keys, path
# identity, monotonic line numbers/offsets, submatch counts
# and span ordering, arbitrary-data shape and stats arithmetic.
# Full JSON syntax, exact key sets, duplicate keys, UTF-8/
# base64 canonicality and match-bytes == lines[start:end] are
# not proven here; the rg differential (always present in CI)
# catches value/key differences. See validate() for detail.
#
# The schema checked here is rg's, as specced in
# docs/step3/replace-json.md section 2 and modelled in
# src/st3_json_event.prr / st3_json_match.prr /
# st3_json_context.prr / st3_json_escape.prr:
#
#   envelope   every line one JSON object, keys exactly
#              {"type","data"}; type one of begin, match,
#              context, end, summary
#   begin      data keys {"path"}; emitted lazily, only for a
#              file with at least one reported line, so begin is
#              never followed directly by end
#   match      data keys {"path","lines","line_number",
#   context    "absolute_offset","submatches"}; line_number is
#              a 1-based integer (never null in CLI mode),
#              absolute_offset a non-negative integer, both
#              strictly increasing within a file; submatches is
#              a list of {"match","start","end"} objects (plus
#              "replacement" iff -r was given), spans half-open
#              byte ranges into the decoded "lines", sorted,
#              non-overlapping, an empty span followed only by
#              a strictly later span, and each submatch's
#              decoded "match" bytes equal to lines[start:end]
#   end        data keys {"path","binary_offset","stats"};
#              binary_offset null or a non-negative integer;
#              per-file stats with searches == 1
#   summary    data keys {"stats","elapsed_total"}; exactly
#              one, always last, even on a zero-match run
#              (where it is the only message)
#   stats      keys exactly {"elapsed","searches",
#              "searches_with_match","bytes_searched",
#              "bytes_printed","matched_lines","matches"};
#              counts are non-negative integers,
#              searches_with_match <= searches, and in normal
#              (non-inverted) mode matched_lines/matches equal
#              the match-event / submatch totals actually
#              emitted, per file and in the summary
#   duration   elapsed / elapsed_total keys exactly
#              {"secs","nanos","human"}, nanos < 1000000000
#   arbitrary  path/lines/match/replacement are one-key
#   data       objects: {"text": ...} iff the bytes are valid
#              UTF-8, else {"bytes": <padded standard base64>};
#              path alone may be null (stdin)
#   ordering   begin (match|context)+ end per file, files do
#              not interleave, path is identical across a
#              file's begin/line/end events, and the stream
#              ends with the single summary
#   submatch   normal mode: match events carry >= 1 submatch,
#   counts     context events carry 0; inverted (-v) mode:
#              match events carry 0, context events carry the
#              submatches found in them
#
# Structural validation runs whether or not rg is present: the
# expected key sets above are rg's keys, hard-coded from the
# spec. When rg IS present each case is also run through
# `rg --json` (with --no-config --color=never --sort path
# --no-ignore, as in scripts/rg_diff.sh) and the streams are
# compared after normalising only the run-dependent values:
# elapsed / elapsed_total / human and bytes_printed (timing
# and self-referential byte counts differ between two rg runs
# too), binary_offset (documented divergence, replace-json.md
# section 4.3: ours is always null), and the order of whole
# per-file begin..end blocks (traversal order is not part of
# the schema; events within a file are compared in order).
# Everything else -- event types, key sets, path, lines,
# line_number, absolute_offset, submatch spans and text,
# replacement, and the deterministic stats fields (searches,
# searches_with_match, bytes_searched, matched_lines,
# matches) -- must match rg exactly. Exit codes are compared
# too (0 = match, 1 = no match). Stderr is not compared.
#
# A missing PRG binary is a FAIL (exit 1): the build did not
# happen. A missing rg only skips the differential half; the
# structural half still gates (awk/grep need no interpreter).
#
# Until --json is wired into the binary this script is
# expected to FAIL: plain-text output is not JSON Lines and
# must not be accepted as a pass.

set -u

case "${1:-}" in
    -h|--help)
        echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/step3_json_check.sh [PRG]"
        exit 0
        ;;
esac
if [ "$#" -gt 1 ]; then
    echo "step3_json_check: too many arguments" >&2
    echo "usage: PRG=/path/to/pirbaba-ripgrep sh scripts/step3_json_check.sh [PRG]" >&2
    exit 2
fi
if [ "$#" -eq 1 ]; then
    PRG=$1
fi

RG=${RG:-rg}

# Repo root = parent of the directory holding this script, so
# corpus paths in the output are identical no matter where the
# script was invoked from.
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 2
repo_root=$(dirname -- "$script_dir")

if [ -z "${PRG:-}" ]; then
    PRG="$repo_root/pirbaba-ripgrep"
else
    case "$PRG" in
        /*) ;;                       # absolute: keep as is
        */*) PRG="$(pwd)/$PRG" ;;    # relative path: anchor at caller cwd
        *) ;;                        # bare name: PATH lookup
    esac
fi

case "$PRG" in
    */*)
        if [ ! -x "$PRG" ]; then
            echo "FAIL step3_json_check: PRG binary not executable: $PRG" >&2
            exit 1
        fi
        ;;
    *)
        if ! command -v "$PRG" >/dev/null 2>&1; then
            echo "FAIL step3_json_check: PRG binary not found: $PRG" >&2
            exit 1
        fi
        ;;
esac


have_rg=1
if ! command -v "$RG" >/dev/null 2>&1; then
    have_rg=0
    echo "step3_json_check: reference rg ('$RG') not found;" \
        "structural validation only, differential half skipped"
fi

cd "$repo_root" || exit 1

for f in tests/corpus/hello.txt tests/corpus/words.txt \
         tests/corpus/many.txt tests/corpus/crlf.txt \
         tests/corpus/nonl.txt tests/corpus/unicode.txt \
         tests/corpus/sub/inner.txt tests/corpus2/context.txt; do
    if [ ! -f "$f" ]; then
        echo "FAIL step3_json_check: corpus file not found: $f" >&2
        exit 1
    fi
done
if [ ! -d tests/corpus/sub ]; then
    echo "FAIL step3_json_check: tests/corpus/sub not found" >&2
    exit 1
fi

if [ "$have_rg" -eq 1 ]; then
    echo "step3_json_check: reference: $("$RG" --version 2>/dev/null | head -n 1)"
fi
echo "step3_json_check: candidate: $PRG"
echo "step3_json_check: validator: awk/grep structural checks"

tmp=$(mktemp -d) || { echo "FAIL step3_json_check: mktemp failed" >&2; exit 1; }
trap 'rm -rf "$tmp"' EXIT INT TERM

# Fixtures the corpus does not carry: JSON string escaping
# (quote, backslash, tab, control character -- all valid
# UTF-8, so "text" with escapes), a non-UTF-8 line ("bytes"),
# a non-UTF-8 path ("bytes"), and stdin input (path null).
printf 'say "needle" \\ needle\tend\nctrl \001 needle\nplain needle\n' \
    >"$tmp/escape.txt"
printf 'bad \377 needle here\nplain needle\n' >"$tmp/nonutf8.txt"
bad_name=$(printf 'bad\377path.txt')
printf 'needle in bad path\n' >"$tmp/$bad_name"
printf 'hello stdin\nno match here\nhello again hello\n' >"$tmp/stdin.txt"

pass=0
fail=0

# validate <label> <invert 0|1> <replacement 0|1> <prg-out> <rg-out|"">
# Structural validation of the candidate stream (and of the rg
# stream, when given, so a schema assumption rg itself breaks
# is reported as such), then the normalised differential diff.
# Prints one FAIL line per problem; exit 0 iff clean.
#
# The validator is awk/grep structural checks, not a JSON
# parser (no Python in Pirbaba repos). It pins: envelope and
# event-order state machine, required keys per event/stats/
# duration, path identity within a block, line_number and
# absolute_offset monotonicity, submatch counts and span
# ordering, arbitrary-data shape (text/bytes/null), and the
# stats arithmetic against the events actually emitted. It
# does NOT prove full JSON syntax, exact key sets (extra keys
# pass here), duplicate keys, UTF-8/base64 canonicality, or
# that match bytes equal lines[start:end]; when rg is present
# the differential diff below catches value/key differences,
# and CI always installs rg before this gate.
validate_stream() {
    # validate_stream <who> <file>; uses v_label/v_invert/v_repl.
    _who=$1
    _file=$2
    _rc=0
    if [ ! -s "$_file" ]; then
        echo "FAIL step3_json_check/$v_label: $_who: empty stdout," \
            "expected at least a summary event"
        return 1
    fi
    if [ -n "$(tail -c 1 "$_file")" ]; then
        echo "FAIL step3_json_check/$v_label: $_who:" \
            "last line is not newline-terminated"
        _rc=1
    fi
    awk -v who="$_who" -v label="$v_label" \
        -v invert="$v_invert" -v repl="$v_repl" '
        function err(msg) {
            print "FAIL step3_json_check/" label ": " msg
            errors++
        }
        function num(line, field,    pat, s) {
            pat = "\"" field "\":-?[0-9]+"
            if (!match(line, pat)) return ""
            s = substr(line, RSTART, RLENGTH)
            sub(/^[^:]*:/, "", s)
            return s
        }
        function occ(line, needle,    n, rest, i) {
            n = 0; rest = line
            while ((i = index(rest, needle)) > 0) {
                n++; rest = substr(rest, i + length(needle))
            }
            return n
        }
        function pathraw(line) {
            if (match(line, /"path":(\{[^}]*\}|null)/))
                return substr(line, RSTART, RLENGTH)
            return ""
        }
        function arb_path(line, where) {
            if (!index(line, "\"path\":null") \
                && !index(line, "\"path\":{\"text\":\"") \
                && !index(line, "\"path\":{\"bytes\":\""))
                err(where ": path is not null/text/bytes arbitrary data")
        }
        function check_duration(line, where,    rest, v) {
            if (length(num(line, "secs")) == 0 || num(line, "secs") < 0)
                err(where ": secs missing or negative")
            rest = line
            while (match(rest, /"nanos":-?[0-9]+/)) {
                v = substr(rest, RSTART + 8, RLENGTH - 8) + 0
                if (v < 0 || v >= 1000000000)
                    err(where ": nanos " v " outside [0, 1000000000)")
                rest = substr(rest, RSTART + RLENGTH)
            }
            if (!index(line, "\"human\":\"") \
                || index(line, "\"human\":\"\""))
                err(where ": human missing or empty")
        }
        function check_stats(line, where, is_end,    keys, i, f) {
            split("elapsed searches searches_with_match bytes_searched bytes_printed matched_lines matches", keys, " ")
            for (i in keys)
                if (!index(line, "\"" keys[i] "\":"))
                    err(where ": stats key " keys[i] " missing")
            check_duration(line, where ".elapsed")
            st_searches = num(line, "searches") + 0
            st_swm = num(line, "searches_with_match") + 0
            st_bytes = num(line, "bytes_searched") + 0
            st_printed = num(line, "bytes_printed") + 0
            st_matched = num(line, "matched_lines") + 0
            st_matches = num(line, "matches") + 0
            split("searches searches_with_match bytes_searched bytes_printed matched_lines matches", keys, " ")
            for (i in keys) {
                f = num(line, keys[i]); if (length(f) > 0) f += 0
                if (length(f) == 0 || f < 0)
                    err(where "." keys[i] ": missing or negative")
            }
            if (st_swm > st_searches)
                err(where ": searches_with_match > searches")
            if (st_matches > 0 && st_matched < 1)
                err(where ": matches > 0 but matched_lines < 1")
            if (st_matches > 0 && st_swm < 1)
                err(where ": matches > 0 but searches_with_match < 1")
            if (!invert && st_matched > st_matches)
                err(where ": matched_lines > matches in normal mode")
            if (is_end && st_searches != 1)
                err(where ": end stats searches != 1")
        }
        BEGIN {
            trans["0,begin"] = 1; trans["0,summary"] = 4
            trans["1,match"] = 2; trans["1,context"] = 2
            trans["2,match"] = 2; trans["2,context"] = 2
            trans["2,end"] = 3
            trans["3,begin"] = 1; trans["3,summary"] = 4
            state = 0; errors = 0; block_count = 0; in_block = 0
            total_match_events = 0; total_subs = 0
            end_bytes = 0; summary_seen = 0
        }
        {
            where = who " line " NR
            if ($0 == "") { err(where ": blank line in JSON Lines stream"); next }
            if (match($0, /^\{"type":"(begin|match|context|end|summary)","data":\{/)) {
                typ = substr($0, 10, RLENGTH - 19)
            } else if (match($0, /^\{"data":\{.*,"type":"summary"\}$/)) {
                # rg summary envelope: data first, type last.
                typ = "summary"
            } else {
                err(where ": not a {type,data} JSON envelope")
                next
            }
            if (substr($0, length($0) - 1) != "}}" && typ != "summary")
                err(where ": event does not end with }}")
            key = state "," typ
            if (key in trans) state = trans[key]
            else err(where ": " typ " event out of order (state " state ")")
            if (typ == "begin") keys = "path"
            else if (typ == "match" || typ == "context") \
                keys = "path lines line_number absolute_offset submatches"
            else if (typ == "end") keys = "path binary_offset stats"
            else keys = "stats elapsed_total"
            split(keys, karr, " ")
            for (i in karr)
                if (!index($0, "\"" karr[i] "\":"))
                    err(where ": " typ " data key " karr[i] " missing")
            if (typ == "begin") {
                arb_path($0, where " begin")
                curpath = pathraw($0)
                block_count++; in_block = 1
                last_ln = 0; last_off = -1
                block_matches = 0; block_subs = 0
                next
            }
            if (typ == "match" || typ == "context") {
                if (!in_block) {
                    err(where ": " typ " event outside any begin/end block")
                    curpath = pathraw($0); block_count++; in_block = 1
                    last_ln = 0; last_off = -1
                    block_matches = 0; block_subs = 0
                }
                if (pathraw($0) != curpath)
                    err(where ": " typ " path differs from begin path")
                arb_path($0, where " " typ)
                if (!index($0, "\"lines\":{\"text\":\"") \
                    && !index($0, "\"lines\":{\"bytes\":\""))
                    err(where ": lines is not text/bytes arbitrary data")
                ln = num($0, "line_number"); if (length(ln) > 0) ln += 0
                if (length(ln) == 0 || ln < 1)
                    err(where ": line_number missing or < 1")
                else if (ln <= last_ln)
                    err(where ": line_number " ln " not after " last_ln)
                else last_ln = ln
                off = num($0, "absolute_offset"); if (length(off) > 0) off += 0
                if (length(off) == 0 || off < 0)
                    err(where ": absolute_offset missing or negative")
                else if (off <= last_off)
                    err(where ": absolute_offset " off " not after " last_off)
                else last_off = off
                subs = occ($0, "\"start\":")
                if (invert) {
                    if (typ == "match" && subs > 0)
                        err(where ": inverted match carries submatches")
                } else {
                    if (typ == "match" && subs == 0)
                        err(where ": match event carries no submatches")
                    if (typ == "context" && subs > 0)
                        err(where ": context carries submatches in normal mode")
                }
                if (occ($0, "\"match\":{\"text\":\"") \
                    + occ($0, "\"match\":{\"bytes\":\"") != subs)
                    err(where ": submatch match-data count != submatch count")
                want_repl = repl ? subs : 0
                if (occ($0, "\"replacement\":{") != want_repl)
                    err(where ": replacement count != " want_repl)
                rest = $0; spans = 0
                prev_start = -1; prev_end = 0; prev_empty = 0
                while (match(rest, /"start":-?[0-9]+,"end":-?[0-9]+/)) {
                    seg = substr(rest, RSTART, RLENGTH)
                    s = seg; sub(/"start":/, "", s); sub(/,.*/, "", s)
                    e = seg; sub(/.*,"end":/, "", e); s += 0; e += 0
                    if (s < 0 || e < s)
                        err(where ": span [" s ", " e ") invalid")
                    if (s < prev_end)
                        err(where ": span [" s ", " e ") overlaps previous")
                    if (prev_empty && s <= prev_start)
                        err(where ": span does not advance past empty span")
                    prev_start = s; prev_end = e; prev_empty = (s == e)
                    spans++
                    rest = substr(rest, RSTART + RLENGTH)
                }
                if (spans != subs)
                    err(where ": start/end span count != submatch count")
                if (typ == "match") {
                    block_matches++; block_subs += subs
                    total_match_events++; total_subs += subs
                }
                next
            }
            if (typ == "end") {
                if (!in_block) {
                    err(where ": end event outside any begin/end block")
                    next
                }
                if (pathraw($0) != curpath)
                    err(where ": end path differs from begin path")
                arb_path($0, where " end")
                bo = num($0, "binary_offset"); if (length(bo) > 0) bo += 0
                if (!index($0, "\"binary_offset\":null") \
                    && (length(bo) == 0 || bo < 0))
                    err(where ": binary_offset not null or non-negative int")
                check_stats($0, where " end.stats", 1)
                end_bytes += st_bytes
                if (!invert) {
                    if (st_swm != 1)
                        err(where ": end searches_with_match != 1")
                    if (st_matched != block_matches)
                        err(where ": end matched_lines != match events in file")
                    if (st_matches != block_subs)
                        err(where ": end matches != submatches in file")
                }
                in_block = 0
                next
            }
            if (typ == "summary") {
                check_stats($0, where " summary.stats", 0)
                sum_searches = st_searches; sum_swm = st_swm
                sum_bytes = st_bytes; sum_matched = st_matched
                sum_matches = st_matches
                if (!index($0, "\"elapsed_total\":{"))
                    err(where ": elapsed_total missing")
                summary_seen++
                next
            }
        }
        END {
            if (state != 4)
                err(who ": stream does not end with exactly one summary")
            if (summary_seen != 1)
                err(who ": summary count " summary_seen " != 1")
            if (summary_seen >= 1) {
                if (sum_searches < 1)
                    err(who ": summary searches < 1")
                if (sum_searches < block_count)
                    err(who ": summary searches < reported files")
                if (sum_bytes < end_bytes)
                    err(who ": summary bytes_searched < sum of end bytes")
                if (!invert) {
                    if (sum_swm != block_count)
                        err(who ": summary searches_with_match != reported files")
                    if (sum_matched != total_match_events)
                        err(who ": summary matched_lines != match events")
                    if (sum_matches != total_subs)
                        err(who ": summary matches != submatches")
                }
            }
            exit(errors > 0)
        }
    ' "$_file" || _rc=1
    return $_rc
}

# normalize_stream <file>: canonical form for the differential
# diff. Summary/end lines are rebuilt from their deterministic
# stats fields (elapsed, bytes_printed and binary_offset are
# run-dependent or a documented divergence, and key order in
# those two envelopes differs between rg and pirbaba-ripgrep);
# other lines pass verbatim. The caller sorts, so per-file
# block order is not compared -- event order within a file is
# gated by the structural state machine and monotonicity
# checks above, not by this diff.
normalize_stream() {
    awk '
        function num(line, field,    pat, s) {
            pat = "\"" field "\":-?[0-9]+"
            if (!match(line, pat)) return "?"
            s = substr(line, RSTART, RLENGTH)
            sub(/^[^:]*:/, "", s)
            return s
        }
        function stats(line) {
            return "searches=" num(line, "searches") \
                " swm=" num(line, "searches_with_match") \
                " bytes_searched=" num(line, "bytes_searched") \
                " matched=" num(line, "matched_lines") \
                " matches=" num(line, "matches")
        }
        /"type":"summary"/ { print "summary " stats($0); next }
        /"type":"end"/ {
            p = ""
            if (match($0, /"path":(\{[^}]*\}|null)/))
                p = substr($0, RSTART, RLENGTH)
            print "end " p " " stats($0)
            next
        }
        { print }
    ' "$1"
}

validate() {
    v_label=$1
    v_invert=$2
    v_repl=$3
    _prg_out=$4
    _rg_out=$5
    _ok=1
    validate_stream prg "$_prg_out" || _ok=0
    if [ -n "$_rg_out" ]; then
        validate_stream rg "$_rg_out" || _ok=0
    fi
    # Diff only structurally clean streams; otherwise the
    # structural errors above are the actionable report.
    if [ "$_ok" -eq 1 ] && [ -n "$_rg_out" ]; then
        normalize_stream "$_prg_out" | LC_ALL=C sort >"$tmp/prg.norm"
        normalize_stream "$_rg_out" | LC_ALL=C sort >"$tmp/rg.norm"
        if ! cmp -s "$tmp/rg.norm" "$tmp/prg.norm"; then
            echo "FAIL step3_json_check/$v_label:" \
                "normalised event stream differs from rg"
            diff "$tmp/rg.norm" "$tmp/prg.norm" 2>/dev/null \
                | head -n 20 | sed 's/^/    /'
            _ok=0
        fi
    fi
    [ "$_ok" -eq 1 ]
}

# run_case <name> <invert 0|1> <replacement 0|1> <input-file> <args...>
# The same args go to both binaries; rg additionally gets the
# presentation flags documented in the header. Input is
# /dev/null except for the stdin case.
run_case() {
    _name=$1
    _invert=$2
    _repl=$3
    _input=$4
    shift 4

    if [ "$have_rg" -eq 1 ]; then
        "$RG" --no-config --color=never --sort path --no-ignore "$@" \
            >"$tmp/rg.out" 2>"$tmp/rg.err" <"$_input"
        _rg_code=$?
        _rg_out="$tmp/rg.out"
    else
        _rg_code=""
        _rg_out=""
    fi

    "$PRG" "$@" >"$tmp/prg.out" 2>"$tmp/prg.err" <"$_input"
    _prg_code=$?

    if [ "$have_rg" -eq 1 ] && [ "$_rg_code" -ne "$_prg_code" ]; then
        echo "FAIL step3_json_check/$_name: exit code" \
            "rg=$_rg_code prg=$_prg_code (args: $*)"
        if [ -s "$tmp/prg.err" ]; then
            echo "--- pirbaba-ripgrep stderr ---"
            sed 's/^/    /' "$tmp/prg.err"
            echo "--- end step3_json_check/$_name ---"
        fi
        fail=$((fail + 1))
        return
    fi

    if validate "$_name" "$_invert" "$_repl" "$tmp/prg.out" "$_rg_out"; then
        echo "ok step3_json_check/$_name"
        pass=$((pass + 1))
    else
        echo "FAIL step3_json_check/$_name (args: $*)"
        if [ -s "$tmp/prg.err" ]; then
            echo "--- pirbaba-ripgrep stderr ---"
            sed 's/^/    /' "$tmp/prg.err"
            echo "--- end step3_json_check/$_name ---"
        fi
        fail=$((fail + 1))
    fi
}

HELLO=tests/corpus/hello.txt
WORDS=tests/corpus/words.txt
MANY=tests/corpus/many.txt
CRLF=tests/corpus/crlf.txt
NONL=tests/corpus/nonl.txt
UNICODE=tests/corpus/unicode.txt
SUB=tests/corpus/sub
CONTEXT=tests/corpus2/context.txt
DEVNULL=/dev/null

# --- basic match / no match -------------------------------------
run_case basic          0 0 "$DEVNULL" --json hello "$HELLO"
run_case nomatch        0 0 "$DEVNULL" --json zzz_no_such_literal_zzz "$HELLO"
run_case only-matching  0 0 "$DEVNULL" --json -o -n hello "$HELLO"

# --- context, replace, invert -----------------------------------
run_case context        0 0 "$DEVNULL" --json -C 1 needle "$CONTEXT"
run_case replace        0 1 "$DEVNULL" --json -r '$2 $1' '(hello) (world)' "$HELLO"
run_case invert         1 0 "$DEVNULL" --json -v hello "$HELLO"

# --- multiple files / recursion ---------------------------------
run_case multi-file     0 0 "$DEVNULL" --json needle "$MANY" "$SUB/inner.txt"
run_case recursive      0 0 "$DEVNULL" --json needle "$SUB"

# --- line endings and unicode -----------------------------------
run_case crlf           0 0 "$DEVNULL" --json needle "$CRLF"
run_case nonl           0 0 "$DEVNULL" --json needle "$NONL"
run_case unicode        0 0 "$DEVNULL" --json needle "$UNICODE"

# --- escaping and arbitrary data --------------------------------
run_case escape         0 0 "$DEVNULL" --json needle "$tmp/escape.txt"
run_case nonutf8-line   0 0 "$DEVNULL" --json needle "$tmp/nonutf8.txt"
run_case nonutf8-path   0 0 "$DEVNULL" --json needle "$tmp/$bad_name"

# --- stdin: path must be null -----------------------------------
run_case stdin          0 0 "$tmp/stdin.txt" --json hello

echo "step3_json_check: $pass passed, $fail failed"
if [ "$fail" -ne 0 ]; then
    echo "FAIL step3_json_check"
    exit 1
fi
echo "PASS step3_json_check"
exit 0
