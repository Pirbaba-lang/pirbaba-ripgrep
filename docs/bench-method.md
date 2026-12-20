# Benchmark method honesty (Step 6)

Distinct from `docs/BENCH.md` (the prescribed method + recorded results)
and `docs/speed-mainpath.md` (where time is spent). This file audits the
gap between the prescription and what the scripts/CI actually do, and
sets the claim tiers Step 6 numbers may use. No new timings here.

## 1. The uncomfortable summary

`BENCH.md` §2/§7/§8 require, for a publishable ratio: correctness gate
first, ≥3 warmups, ≥10 timed runs, interleaved binaries, median/median,
environment record, quiet named machine — and state CI timings are
"smoke checks at best", never a publishable ratio.

The numbers this project actually quotes (Step 4: 6.00× small, 26.45×
large-literal, 25.75× regex, 5.00× no-match, all "× slower" vs rg) come
from CI running `bench/run_bench.sh` at its defaults. That script
violates the prescription on almost every axis:

| Prescribed (`BENCH.md`) | Actual (`run_bench.sh` in CI) |
|---|---|
| Correctness gate before timing | None. Exit >1 only warns *after* timing; output never compared |
| ≥3 warmups, ≥10 runs | 1 warmup, `RUNS=5` |
| Interleaved ABAB | Sequential blocks: all rg, then all prg (drift gifts one side) |
| Median, min/max, stddev | Integer **mean** only; no spread reported |
| Environment record | Pattern/corpus/runs/paths only — no versions, commit, CPU in bench output |
| Quiet named machine | Shared `ubuntu-latest` runner, `|| true` (failure cannot fail CI) |

So the quoted ratios are **CI smoke means**, useful as an order of
magnitude ("roughly 5–25× slower, workload-dependent") and as a
regression alarm. They are not `BENCH.md`-compliant measurements and
must not be quoted to two decimals as if they were.

Evidence of the noise floor: same fixtures, Step 3 → Step 4 moved
4.67× → 6.00× (small) and 21.33× → 26.45× (large) — a ~25–28% swing
that cannot be separated from runner variance. Any Step 6 change
claiming <~30% movement from a single CI run is claiming noise.

## 2. Other method debts, by script

- **Quantisation.** `run_bench.sh` truncates to integer ms. At rg's
  5–15 ms/run, 1 ms is 7–20% of the denominator; the second decimal of
  every ratio derived from it is fiction. Report CI ratios as `~6×`,
  `~26×`.
- **Threading is uncontrolled.** Headline invocations pass no `-j`, so
  the ratio mixes each tool's default threading/walk model with scan
  speed. The CI `-j4` vs `-j1` check is a single `time` run each,
  output to a file (not `/dev/null`), compared only prg-vs-prg. It
  proves output identity, not a scaling factor.
- **Corpus is narrow.** `gen_corpus.sh` is deterministic (good) but
  synthetic: repeated filler, `needle` every 100 lines, 100×1000 and
  1000×1000. No `.gitignore`/hidden/binary mix, no near-match, dense,
  long-line, or real source tree in the headline set. Warm page cache
  only; stdout to `/dev/null` (no terminal/pipe cost). Startup is
  included (correct) but never isolated, so the small-corpus ratio is
  partly a startup ratio.
- **Better scripts exist but aren't the headline.** `wired_bench.sh`
  gates on counts known by construction, interleaves with alternating
  start, reports median/min/max/mean — but defaults to `RUNS=5
  WARMUP=1` (its header says use ≥10/≥3 to publish) and does not run
  in CI. `bench_literal.sh`/`bench_regex.sh`/`step2_*`/`step3_*` each
  pick their own defaults (5–10 runs, 1–3 warmups, mean or median,
  gate or count-check). Numbers from different scripts are not
  comparable until their settings are stated.
- **Count-gate ≠ output equality.** Where gates exist they compare
  match counts + exit codes, not matched bytes (deliberate: walk order
  and display format are parity items). A same-count/wrong-lines bug
  would pass a bench gate; `rg_diff` is the guard, so a bench number
  is only as honest as the diff run beside it.

## 3. Claim tiers for Step 6

1. **Smoke (CI `run_bench.sh`, as-is):** may say "~N× slower on CI,
   same fixtures" and flag gross regressions. May not claim an
   improvement/regression under ~30%, a ranking between close
   workloads, or parity.
2. **Directional (local, `wired_bench.sh`-style, `RUNS≥10 WARMUP≥3`,
   gate passed):** may compare two prg builds or prg-vs-rg on the
   named workloads/machine. Must state machine, versions, settings.
3. **Publishable (`BENCH.md` §5–§8 in full):** the only tier allowed
   in README/release text without the word "CI" attached.

Every quoted number, any tier, carries: workload (corpus + pattern +
flags incl. `-j`), gate result, n/warmup, statistic (mean vs median),
machine/CI, prg commit + Pirbaba version, rg version, direction in
words ("× slower"). Missing field = write `unknown`, per `BENCH.md` §6.

## 4. Fix list (smallest first, before new speed claims)

1. `run_bench.sh`: nanosecond timing, median + min/max, interleaved
   rounds, pre-timing count/exit gate that fails the bench (drop
   `|| true` for the gate, keep it for timing if CI must stay green).
2. Pin `-j1` headline rows; report `-jN` as separate rows, both tools.
3. Print prg/rg/Pirbaba versions + commit in bench output.
4. Add near-match + dense-match + many-small-files rows (the shapes
   `speed-mainpath.md` B1/B5/B6 predict matter); keep the old rows so
   history stays comparable, labelled smoke-tier.
5. For a Step 6 speed claim: ≥3 CI runs, median of medians, or one
   tier-2 local run — and publish the losing workloads too.

Until 1–3 land, the honest status line is: **method prescribed in
`BENCH.md`; headline numbers are CI smoke means, ~5–26× slower than
rg depending on workload; no parity or improvement claim.**
