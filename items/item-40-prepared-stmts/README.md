# item-40 — named prepared statements on the 33 rules (REVERTED — right fix, wrong order)

**Verdict: reverted. Every component got faster; end-to-end latency got worse.**
This is the most informative negative result of session 3 — read the mechanism before
re-attempting it, because it *is* worth re-attempting.

Control: `item-38-pool-bound-ceiling` (same pool bound, same TP perf build, same dataset).
Use `evidence/` here for the cold run and `warm/evidence/` for the run that counts.

## What it did to every component — all improvements

| | before | after (warm) | |
|---|---|---|---|
| Postgres CPU-ms/txn @ 84 | 41.69 | **23.90** | −43 % |
| Postgres CPU-ms/txn @ 96 | 59.10 | 43.23 | −27 % |
| Postgres CPU-ms/txn @ 108 | 76.44 | 64.76 | −15 % |
| Σ all 33 rules' `prcgTm` @ 84 | 154.2 ms | **124.8 ms** | −19 % |
| rules that got faster | — | **32 of 33** | |
| core run queue @ 108 | **18** | **1** | contention gone |
| round trip @ 108 | 5431 ms | **802 ms** | 6.8× |

The premise held exactly: planning an unnamed rule query costs 1.63–1.84 ms against ~1.3 ms
to execute it, ~34 times per transaction, and naming the statements reclaims it.

## What it did to the metric — worse

| rate | before | after (warm) | |
|---|---|---|---|
| 84 txn/s | 52.9 ms | **121.4 ms** | worse |
| 96 txn/s | 114.3 ms | **145.5 ms** | worse |
| 108 txn/s | 5431 ms | 802 ms | better, still fails |

100 % completion and zero Valkey leaks at every rate. Qualified ceiling **96 either way**,
but with much less headroom (145.5 vs 114.3 ms), so on the SLA metric this is a regression.

## Why — the fan-out got faster, so the fan-in got burstier

TP's **CPU barely moved** (29.26 → 30.59 ms/txn) while its **stage time nearly quadrupled**:

| @ 84 txn/s | before | after |
|---|---|---|
| typology p95 | 6.7 ms | **25.6 ms** |
| TADProc p95 | 11.2 ms | 21.2 ms |
| TMS dataprep p95 | 10.6 ms | 17.2 ms |
| host busy | 66.4 % | 69.9 % |
| run queue | 2 | 1 |

Flat CPU with quadrupled stage time is **queueing, not work**. The rules finishing 19 %
sooner means all 34 rule results land on the typology processor in a tighter burst. Same
total work, burstier arrival — and TP is the bottleneck service, so it has the least slack
to absorb a spike.

That also explains the shape across rates. At 108, where the system was drowning in
Postgres contention, removing that work is worth far more than the added burstiness
(5431 → 802 ms). At 84 and 96, where Postgres had headroom, only the burstiness shows.

## Why this is worth re-attempting

It is the only change measured in session 3 that materially improves **108 txn/s**, and it
is the only one that removes the superlinear growth in Postgres cost per transaction
(41.7 → 59.1 → 76.4 across rates, the signature that put it top of the list). It needs the
fan-in to absorb the burst first. Sequence it **after** whichever of these wins:

- more TP worker capacity (`MAX_CPU` above 8 — note an env change needs a recreate, which
  wipes both shims, so re-apply them after)
- the Valkey serialisation point — TP issues 35 `SADD`+`SCARD` per transaction against a
  single-threaded Valkey; under a concentrated burst that is a plausible queue
- anything that lowers TP's residual ~30 CPU-ms/txn

## Two process notes

**The cold run was misleading and nearly produced a false correctness alarm.** Measured
four minutes after `docker restart` on all 33 rule containers, the first run reported
86.5 % completion at 84 txn/s with **533 orphaned Valkey keys** — which reads as lost
verdicts. The warm re-run: 100 % completion, zero leaks. The 510 transactions missing at
the 84 stage matched the leak count almost exactly, i.e. one cold-start cascade in stage
one. Trap 1 in `CONTINUE.md` was already written down and was still walked into.

This change has a specific cold cost others do not: each named statement must be prepared
**once per connection**, and with 33 rules × 3 pools × 4 connections there are many
first-executions to pay before any are reused.

**Lower CPU does not imply lower latency.** `cpu_ms_per_txn` fell everywhere while the
metric got worse. CPU accounting cannot see queueing; stage timings can. Read both.

## Reverting

```bash
bash _lib/rule-pg-autoname.sh off     # strips from the marker, leaves the pool bound intact
bash _lib/rule-pg-autoname.sh status  # expect patched=0 clean=33
bash _lib/pg-poolmax.sh status        # expect patched=39 -- confirm this survived
```

The autoname shim was applied *on top of* the pool shim, so stripping at the autoname
marker leaves the pool bound in place. Verified after the revert: `patched=0 clean=33` and
`patched=39` respectively.
