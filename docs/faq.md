# FAQ

Short answers for users. For the long-form project FAQ, see
[`FAQ.md`](FAQ.md); for exact feature status, see
[`PARITY.md`](PARITY.md).

## Is this a drop-in replacement for ripgrep?

No. It is a Pirbaba (Banglish) clone of ripgrep built to dogfood the
language. A broad subset of flags works, but some areas remain subsets
or model-only. Check `PARITY.md` before relying on a flag.

## Why is a file not searched?

By default, recursive search skips hidden entries, binary files, and
paths excluded by ignore files such as `.gitignore`. Name the file
explicitly, or use `--hidden`, `--no-ignore`, or `-a`/`--text` as
appropriate.

## Why did my pattern not match?

The pattern is a regular expression unless `-F`/`--fixed-strings` is
given. Use `-F` for literal text containing regex metacharacters.
Case behaviour is controlled by `-i`, `-S`/`--smart-case`, and `-s`.

## Does `-P`/`--pcre2` support lookaround and backreferences?

Not yet in the shipped binary. Such patterns fail honestly with exit
code 2 instead of being silently approximated. Ordinary patterns run
on the built-in engine.

## How fast is it?

Only measured numbers count; see [`BENCH.md`](BENCH.md). The last
recorded Step 4 measurement was slower than ripgrep on both the small
and large corpora. Do not quote that as a Step 6 result: Step 6 needs
its own CI benchmark before any new speed claim.

## What do exit codes mean?

`0` means a match was found, `1` means no match, and `2` means an
error such as a bad flag, invalid pattern, or unreadable path.

## Where do I report a Pirbaba language problem?

Log it in [`PIRBABA_PROBLEMS.md`](PIRBABA_PROBLEMS.md) with a minimal
reproduction, following [`PROBLEMS_PROTOCOL.md`](PROBLEMS_PROTOCOL.md).
Workarounds should name the problem they work around so they can be
removed when the language fix lands.

## What licence applies?

No licence has been chosen yet; that decision is the owner's. The
upstream ripgrep project is MIT/Unlicense, but that does not choose
this project's licence.
