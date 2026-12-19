#!/bin/sh
# step3_json_check.sh -- Step 3 gate: validate the structure of
# `pirbaba-ripgrep --json` output against the `rg --json` schema,
# and, when a reference rg is available, diff the two event
# streams key-for-key and value-for-value.
#
# Usage:
#   PRG=/path/to/pirbaba-ripgrep sh scripts/step3_json_check.sh
#   sh scripts/step3_json_check.sh [/path/to/pirbaba-ripgrep]
#
# Env:
#   PRG      pirbaba-ripgrep binary (default: ./pirbaba-ripgrep
#            in the repo root; a positional argument overrides it)
#   RG       reference ripgrep binary (default: rg, from PATH)
#   PYTHON3  python3 interpreter for JSON validation
#            (default: python3, from PATH)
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
# happen. A missing python3 is a SKIP (exit 0), like rg_diff.sh
# without rg: the structure cannot be judged without a JSON
# parser, and CI images without one must not go red for that
# reason alone. A missing rg only skips the differential half;
# the structural half still gates.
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
PYTHON3=${PYTHON3:-python3}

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

if ! command -v "$PYTHON3" >/dev/null 2>&1; then
    echo "SKIP step3_json_check: python3 ('$PYTHON3') not found in PATH"
    exit 0
fi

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
echo "step3_json_check: validator: $("$PYTHON3" --version 2>&1 | head -n 1)"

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
validate() {
    "$PYTHON3" - "$@" <<'PYEOF'
import base64
import copy
import json
import sys

label = sys.argv[1]
invert = int(sys.argv[2])
want_replacement = int(sys.argv[3])
prg_path = sys.argv[4]
rg_path = sys.argv[5]

errors = []


def err(msg):
    errors.append(msg)


# rg --json key sets (docs/step3/replace-json.md section 2).
DATA_KEYS = {
    "begin": {"path"},
    "match": {"path", "lines", "line_number", "absolute_offset",
              "submatches"},
    "context": {"path", "lines", "line_number", "absolute_offset",
                "submatches"},
    "end": {"path", "binary_offset", "stats"},
    "summary": {"stats", "elapsed_total"},
}
STATS_KEYS = {"elapsed", "searches", "searches_with_match",
              "bytes_searched", "bytes_printed", "matched_lines",
              "matches"}
STATS_COUNTS = ["searches", "searches_with_match", "bytes_searched",
                "bytes_printed", "matched_lines", "matches"]
DURATION_KEYS = {"secs", "nanos", "human"}

# Event-order state machine (src/st3_json_event.prr): begin is
# lazy, so begin -> end is invalid; summary exactly once, last.
TRANSITIONS = {
    (0, "begin"): 1, (0, "summary"): 4,
    (1, "match"): 2, (1, "context"): 2,
    (2, "match"): 2, (2, "context"): 2, (2, "end"): 3,
    (3, "begin"): 1, (3, "summary"): 4,
}


def is_int(value):
    return type(value) is int  # bool is not an integer here


def no_duplicates(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise ValueError("duplicate key %r" % (key,))
        obj[key] = value
    return obj


def bad_constant(name):
    raise ValueError("non-JSON constant %s" % (name,))


def arb_bytes(value, where, allow_null):
    """Decode an arbitrary-data object; return its bytes.

    Exactly one of {"text"} / {"bytes"}; "bytes" is padded
    standard base64 of data that is NOT valid UTF-8 (rg would
    have used "text" otherwise). None is returned only for a
    null path; b"" is returned after recording an error.
    """
    if value is None:
        if not allow_null:
            err("%s: null not allowed here" % where)
        return None
    if not isinstance(value, dict):
        err("%s: arbitrary-data value is %s, expected object"
            % (where, type(value).__name__))
        return b""
    keys = set(value)
    if keys == {"text"}:
        text = value["text"]
        if not isinstance(text, str):
            err("%s.text: not a string" % where)
            return b""
        try:
            return text.encode("utf-8")
        except UnicodeEncodeError:
            err("%s.text: lone surrogate, not valid Unicode" % where)
            return b""
    if keys == {"bytes"}:
        raw = value["bytes"]
        if not isinstance(raw, str):
            err("%s.bytes: not a string" % where)
            return b""
        try:
            decoded = base64.b64decode(raw, validate=True)
        except Exception:
            err("%s.bytes: not valid padded base64" % where)
            return b""
        if base64.b64encode(decoded).decode("ascii") != raw:
            err("%s.bytes: base64 is not in canonical padded form"
                % where)
        try:
            decoded.decode("utf-8")
            err("%s.bytes: decodes as valid UTF-8, rg would use "
                "\"text\"" % where)
        except UnicodeDecodeError:
            pass
        return decoded
    err("%s: arbitrary-data keys %s, expected ['text'] or ['bytes']"
        % (where, sorted(keys)))
    return b""


def check_duration(value, where):
    if not isinstance(value, dict) or set(value) != DURATION_KEYS:
        err("%s: duration keys %s, expected %s"
            % (where,
               sorted(value) if isinstance(value, dict) else
               type(value).__name__,
               sorted(DURATION_KEYS)))
        return
    if not is_int(value["secs"]) or value["secs"] < 0:
        err("%s.secs: %r, expected non-negative integer"
            % (where, value["secs"]))
    if not is_int(value["nanos"]) or not 0 <= value["nanos"] < 1000000000:
        err("%s.nanos: %r, expected integer in [0, 1000000000)"
            % (where, value["nanos"]))
    if not isinstance(value["human"], str) or not value["human"]:
        err("%s.human: %r, expected non-empty string"
            % (where, value["human"]))


def check_stats(value, where, is_end):
    """Validate a stats object; return it ({} after an error)."""
    if not isinstance(value, dict):
        err("%s: stats is %s, expected object"
            % (where, type(value).__name__))
        return {}
    if set(value) != STATS_KEYS:
        err("%s: stats keys %s, expected rg keys %s"
            % (where, sorted(value), sorted(STATS_KEYS)))
    if "elapsed" in value:
        check_duration(value["elapsed"], where + ".elapsed")
    for field in STATS_COUNTS:
        if field in value and (not is_int(value[field])
                               or value[field] < 0):
            err("%s.%s: %r, expected non-negative integer"
                % (where, field, value[field]))
    searches = value.get("searches")
    with_match = value.get("searches_with_match")
    matched_lines = value.get("matched_lines")
    matches = value.get("matches")
    if is_int(searches) and is_int(with_match) \
            and with_match > searches:
        err("%s: searches_with_match %d > searches %d"
            % (where, with_match, searches))
    if is_int(matches) and matches > 0:
        if is_int(matched_lines) and matched_lines < 1:
            err("%s: matches %d but matched_lines %d"
                % (where, matches, matched_lines))
        if is_int(with_match) and with_match < 1:
            err("%s: matches %d but searches_with_match %d"
                % (where, matches, with_match))
    if not invert and is_int(matches) and is_int(matched_lines) \
            and matched_lines > matches:
        err("%s: matched_lines %d > matches %d in normal mode"
            % (where, matched_lines, matches))
    if is_end and is_int(searches) and searches != 1:
        err("%s: end stats searches %d, expected 1"
            % (where, searches))
    return value


def canon_stats(value):
    if not isinstance(value, dict):
        return value
    out = copy.deepcopy(value)
    if "elapsed" in out:
        out["elapsed"] = "<duration>"
    if "bytes_printed" in out:
        out["bytes_printed"] = "<bytes_printed>"
    return out


def canon_event(typ, data):
    out = copy.deepcopy(data)
    if typ == "end":
        if "binary_offset" in out:
            out["binary_offset"] = "<binary_offset>"
        if "stats" in out:
            out["stats"] = canon_stats(out["stats"])
    if typ == "summary":
        if "stats" in out:
            out["stats"] = canon_stats(out["stats"])
        if "elapsed_total" in out:
            out["elapsed_total"] = "<duration>"
    return {"type": typ, "data": out}


def load_stream(path, who):
    with open(path, "rb") as handle:
        raw = handle.read()
    if not raw:
        err("%s: empty stdout, expected at least a summary event"
            % who)
        return []
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        err("%s: stdout is not valid UTF-8; --json output must be "
            "(non-UTF-8 data travels base64 under \"bytes\")" % who)
        return []
    if not text.endswith("\n"):
        err("%s: last line is not newline-terminated" % who)
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    events = []
    for index, line in enumerate(lines):
        if line == "":
            err("%s line %d: blank line in JSON Lines stream"
                % (who, index + 1))
            continue
        try:
            event = json.loads(line, object_pairs_hook=no_duplicates,
                               parse_constant=bad_constant)
        except ValueError as exc:
            err("%s line %d: invalid JSON: %s"
                % (who, index + 1, exc))
            continue
        events.append((index + 1, event))
    return events


def validate_stream(events, who):
    """Validate one stream; return its canonical form.

    Canonical form groups each file's begin..end events under
    its path (block order across files is traversal order, not
    schema) and keeps the summary apart, with run-dependent
    values normalised as documented in the script header.
    """
    state = 0
    blocks = {}          # path key -> list of blocks (event lists)
    block_count = 0
    current = None       # per-file bookkeeping dict
    summary = None
    summary_stats = {}
    total_match_events = 0
    total_submatches = 0
    end_bytes_searched = 0

    def path_key(value):
        return json.dumps(value, sort_keys=True, ensure_ascii=False)

    for lineno, event in events:
        where = "%s line %d" % (who, lineno)
        if not isinstance(event, dict):
            err("%s: event is %s, expected object"
                % (where, type(event).__name__))
            continue
        if set(event) != {"type", "data"}:
            err("%s: envelope keys %s, expected ['data', 'type']"
                % (where, sorted(event)))
            continue
        typ = event["type"]
        data = event["data"]
        if typ not in DATA_KEYS:
            err("%s: unknown event type %r" % (where, typ))
            continue
        if not isinstance(data, dict):
            err("%s: %s data is %s, expected object"
                % (where, typ, type(data).__name__))
            continue
        if set(data) != DATA_KEYS[typ]:
            err("%s: %s data keys %s, expected rg keys %s"
                % (where, typ, sorted(data), sorted(DATA_KEYS[typ])))

        nxt = TRANSITIONS.get((state, typ))
        if nxt is None:
            err("%s: %s event out of order (stream state %d)"
                % (where, typ, state))
        else:
            state = nxt

        if typ == "begin":
            arb_bytes(data.get("path"), where + " begin.path", True)
            current = {
                "path": data.get("path"),
                "events": [],
                "last_line_number": 0,
                "last_offset": -1,
                "match_events": 0,
                "submatches": 0,
            }
            blocks.setdefault(path_key(current["path"]),
                              []).append(current["events"])
            block_count += 1
            current["events"].append(canon_event(typ, data))
            continue

        if typ in ("match", "context"):
            if current is None:
                err("%s: %s event outside any begin/end block"
                    % (where, typ))
                current = {
                    "path": data.get("path"), "events": [],
                    "last_line_number": 0, "last_offset": -1,
                    "match_events": 0, "submatches": 0,
                }
                blocks.setdefault(path_key(current["path"]),
                                  []).append(current["events"])
                block_count += 1
            if data.get("path") != current["path"]:
                err("%s: %s path %r differs from begin path %r"
                    % (where, typ, data.get("path"),
                       current["path"]))
            arb_bytes(data.get("path"),
                      where + " " + typ + ".path", True)
            lines = arb_bytes(data.get("lines"),
                              where + " " + typ + ".lines", False)
            if lines is None:
                lines = b""

            line_number = data.get("line_number")
            if not is_int(line_number) or line_number < 1:
                err("%s: %s line_number %r, expected 1-based "
                    "integer (never null in CLI mode)"
                    % (where, typ, line_number))
            elif line_number <= current["last_line_number"]:
                err("%s: %s line_number %d not after previous %d "
                    "in this file"
                    % (where, typ, line_number,
                       current["last_line_number"]))
            else:
                current["last_line_number"] = line_number

            offset = data.get("absolute_offset")
            if not is_int(offset) or offset < 0:
                err("%s: %s absolute_offset %r, expected "
                    "non-negative integer" % (where, typ, offset))
            elif offset <= current["last_offset"]:
                err("%s: %s absolute_offset %d not after previous "
                    "%d in this file"
                    % (where, typ, offset, current["last_offset"]))
            else:
                current["last_offset"] = offset

            subs = data.get("submatches")
            if not isinstance(subs, list):
                err("%s: %s submatches is %s, expected list"
                    % (where, typ, type(subs).__name__))
                subs = []
            if invert:
                if typ == "match" and subs:
                    err("%s: inverted match event carries %d "
                        "submatches, expected 0" % (where, len(subs)))
            else:
                if typ == "match" and not subs:
                    err("%s: match event carries no submatches"
                        % where)
                if typ == "context" and subs:
                    err("%s: context event carries %d submatches, "
                        "expected 0 in normal mode"
                        % (where, len(subs)))

            want_keys = {"match", "start", "end"}
            if want_replacement:
                want_keys.add("replacement")
            prev_start = -1
            prev_end = 0
            prev_empty = False
            for index, sub in enumerate(subs):
                swhere = "%s %s submatches[%d]" % (where, typ, index)
                if not isinstance(sub, dict):
                    err("%s: %s, expected object"
                        % (swhere, type(sub).__name__))
                    continue
                if set(sub) != want_keys:
                    err("%s: keys %s, expected rg keys %s"
                        % (swhere, sorted(sub), sorted(want_keys)))
                match_bytes = arb_bytes(sub.get("match"),
                                        swhere + ".match", False)
                if "replacement" in sub:
                    arb_bytes(sub.get("replacement"),
                              swhere + ".replacement", False)
                start = sub.get("start")
                end = sub.get("end")
                if not is_int(start) or not is_int(end):
                    err("%s: start/end %r/%r, expected integers"
                        % (swhere, start, end))
                    continue
                if not 0 <= start <= end <= len(lines):
                    err("%s: span [%d, %d) outside lines of %d "
                        "bytes" % (swhere, start, end, len(lines)))
                elif match_bytes is not None \
                        and match_bytes != lines[start:end]:
                    err("%s: match bytes %r != lines[%d:%d] %r"
                        % (swhere, match_bytes, start, end,
                           lines[start:end]))
                if start < prev_end:
                    err("%s: span [%d, %d) overlaps or precedes "
                        "previous submatch ending at %d"
                        % (swhere, start, end, prev_end))
                if prev_empty and start <= prev_start:
                    err("%s: submatch at %d does not advance past "
                        "previous empty submatch at %d"
                        % (swhere, start, prev_start))
                prev_start = start
                prev_end = end
                prev_empty = start == end

            if typ == "match":
                current["match_events"] += 1
                current["submatches"] += len(subs)
                total_match_events += 1
                total_submatches += len(subs)
            current["events"].append(canon_event(typ, data))
            continue

        if typ == "end":
            if current is None:
                err("%s: end event outside any begin/end block"
                    % where)
                continue
            if data.get("path") != current["path"]:
                err("%s: end path %r differs from begin path %r"
                    % (where, data.get("path"), current["path"]))
            arb_bytes(data.get("path"), where + " end.path", True)
            binary_offset = data.get("binary_offset")
            if binary_offset is not None and (
                    not is_int(binary_offset) or binary_offset < 0):
                err("%s: binary_offset %r, expected null or "
                    "non-negative integer" % (where, binary_offset))
            stats = check_stats(data.get("stats"),
                                where + " end.stats", True)
            if is_int(stats.get("bytes_searched")):
                end_bytes_searched += stats["bytes_searched"]
            if not invert:
                if is_int(stats.get("searches_with_match")) \
                        and stats["searches_with_match"] != 1:
                    err("%s: end stats searches_with_match %d, "
                        "expected 1 for a reported file"
                        % (where, stats["searches_with_match"]))
                if is_int(stats.get("matched_lines")) \
                        and stats["matched_lines"] \
                        != current["match_events"]:
                    err("%s: end stats matched_lines %d != %d "
                        "match events emitted for this file"
                        % (where, stats["matched_lines"],
                           current["match_events"]))
                if is_int(stats.get("matches")) \
                        and stats["matches"] != current["submatches"]:
                    err("%s: end stats matches %d != %d submatches "
                        "emitted for this file"
                        % (where, stats["matches"],
                           current["submatches"]))
            current["events"].append(canon_event(typ, data))
            current = None
            continue

        if typ == "summary":
            summary_stats = check_stats(data.get("stats"),
                                        where + " summary.stats",
                                        False)
            check_duration(data.get("elapsed_total"),
                           where + " summary.elapsed_total")
            summary = canon_event(typ, data)
            continue

    if state != 4:
        err("%s: stream does not end with exactly one summary "
            "event (final state %d)" % (who, state))
    if summary is None:
        err("%s: no summary event" % who)

    searches = summary_stats.get("searches")
    if is_int(searches):
        if searches < 1:
            err("%s: summary searches %d, expected at least 1"
                % (who, searches))
        if searches < block_count:
            err("%s: summary searches %d < %d reported files"
                % (who, searches, block_count))
    if is_int(summary_stats.get("bytes_searched")) \
            and summary_stats["bytes_searched"] < end_bytes_searched:
        err("%s: summary bytes_searched %d < sum of end "
            "bytes_searched %d"
            % (who, summary_stats["bytes_searched"],
               end_bytes_searched))
    if not invert:
        with_match = summary_stats.get("searches_with_match")
        if is_int(with_match) and with_match != block_count:
            err("%s: summary searches_with_match %d != %d "
                "reported files" % (who, with_match, block_count))
        matched_lines = summary_stats.get("matched_lines")
        if is_int(matched_lines) \
                and matched_lines != total_match_events:
            err("%s: summary matched_lines %d != %d match events "
                "emitted" % (who, matched_lines, total_match_events))
        matches = summary_stats.get("matches")
        if is_int(matches) and matches != total_submatches:
            err("%s: summary matches %d != %d submatches emitted"
                % (who, matches, total_submatches))

    return {"blocks": blocks, "summary": summary}


def dump(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False)


prg_canon = validate_stream(load_stream(prg_path, "prg"), "prg")

if rg_path:
    rg_canon = validate_stream(load_stream(rg_path, "rg"), "rg")
    # Diff only structurally clean streams; otherwise the
    # structural errors above are the actionable report.
    if not errors and prg_canon != rg_canon:
        if prg_canon["summary"] != rg_canon["summary"]:
            err("summary differs from rg:\n    rg:  %s\n    prg: %s"
                % (dump(rg_canon["summary"]),
                   dump(prg_canon["summary"])))
        prg_blocks = prg_canon["blocks"]
        rg_blocks = rg_canon["blocks"]
        for key in sorted(set(prg_blocks) | set(rg_blocks)):
            if prg_blocks.get(key) == rg_blocks.get(key):
                continue
            err("events for path %s differ from rg" % key)
            want = rg_blocks.get(key) or []
            got = prg_blocks.get(key) or []
            for index in range(max(len(want), len(got))):
                want_block = want[index] if index < len(want) else []
                got_block = got[index] if index < len(got) else []
                if want_block == got_block:
                    continue
                for pos in range(max(len(want_block),
                                     len(got_block))):
                    want_event = want_block[pos] \
                        if pos < len(want_block) else None
                    got_event = got_block[pos] \
                        if pos < len(got_block) else None
                    if want_event != got_event:
                        err("first differing event #%d:\n"
                            "    rg:  %s\n    prg: %s"
                            % (pos + 1, dump(want_event),
                               dump(got_event)))
                        break
                break

if errors:
    for message in errors:
        print("FAIL step3_json_check/%s: %s" % (label, message))
    sys.exit(1)
sys.exit(0)
PYEOF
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
