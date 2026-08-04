# item-41-revert-verify — verify revert restored the certified state

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **96 txn/s** (+0 vs item-38-pool-bound-ceiling) |
| Lossless throughput | 96 txn/s |
| Overall completion | 100.0 % (8100/8100) |
| pacs002 rows before run | 421,069 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

> ⚠ **Dataset differs by 18 %** from the comparison item
> (357,169 → 421,069 pacs002 rows).
> Rule cost is history-sensitive; treat the delta as indicative, not attributed.

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 84/s | 83.81 | 3780 | 3780 | 100.0 % | **446.0** | 139.6 | 2350.8 | 3339.7 | ❌ fail |
| 96/s | 95.80 | 4320 | 4320 | 100.0 % | **158.0** | 103.2 | 431.6 | 1184.5 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["84", "96"]
    y-axis "mean round trip (ms)" 0 --> 491
    line [446.0, 158.0]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **96 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **74.7 % busy** (25.3 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 26.62 ms
ed-1       │████████████                            │ 8.02 ms
tms-1      │█████████▊                              │ 6.52 ms
nats-1     │█████████                               │ 6.00 ms
valkey-1   │████▌                                   │ 2.99 ms
tadp-1     │████▍                                   │ 2.95 ms
rule-020-1 │███▏                                    │ 2.06 ms
rule-011-1 │███                                     │ 2.03 ms
rule-075-1 │███                                     │ 2.01 ms
rule-048-1 │███                                     │ 2.01 ms
rule-010-1 │███                                     │ 1.99 ms
rule-054-1 │██▉                                     │ 1.94 ms
rule-063-1 │██▊                                     │ 1.87 ms
rule-007-1 │██▊                                     │ 1.86 ms
…          │                                        │ 38.66 ms in 28 more
```

Total across all containers: **107.5 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **36.6 % busy** (63.4 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 59.55 ms
```

Total across all containers: **59.5 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 4320 transactions. Sum of means: **442.9 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
021@1.0.0 │████████████████████████████████████████│ 33.86 ms
020@1.0.0 │██████████████████████████████████████▏ │ 32.25 ms
006@1.0.0 │███████████████████████████████████▉    │ 30.37 ms
018@1.0.0 │███████████████████████████████████▊    │ 30.26 ms
054@1.0.0 │████████████████████████████████▋       │ 27.64 ms
063@1.0.0 │████████████████████████████▎           │ 23.88 ms
074@1.0.0 │██████████████████████████▏             │ 22.13 ms
048@1.0.0 │█████████████████████████▉              │ 21.95 ms
075@1.0.0 │███████████████████▋                    │ 16.57 ms
024@1.0.0 │██████████████████▏                     │ 15.32 ms
007@1.0.0 │████████████████▊                       │ 14.18 ms
003@1.0.0 │███████████████▉                        │ 13.45 ms
001@1.0.0 │███████████████▌                        │ 13.13 ms
004@1.0.0 │████████████▉                           │ 10.86 ms
026@1.0.0 │████████████                            │ 10.19 ms
…         │                                        │ 126.86 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 021@1.0.0 | 4320 | 33.86 | 101.11 | 678.55 |
| 020@1.0.0 | 4320 | 32.25 | 65.30 | 683.85 |
| 006@1.0.0 | 4320 | 30.37 | 174.94 | 513.84 |
| 018@1.0.0 | 4320 | 30.26 | 171.51 | 552.76 |
| 054@1.0.0 | 4320 | 27.64 | 131.40 | 526.40 |
| 063@1.0.0 | 4320 | 23.88 | 68.34 | 477.74 |
| 074@1.0.0 | 4320 | 22.13 | 78.69 | 461.30 |
| 048@1.0.0 | 4320 | 21.95 | 120.39 | 488.56 |
| 075@1.0.0 | 4320 | 16.57 | 42.82 | 417.42 |
| 024@1.0.0 | 4320 | 15.32 | 25.70 | 410.32 |
| 007@1.0.0 | 4320 | 14.18 | 23.53 | 552.18 |
| 003@1.0.0 | 4320 | 13.45 | 26.28 | 489.19 |
| 001@1.0.0 | 4320 | 13.13 | 24.54 | 472.69 |
| 004@1.0.0 | 4320 | 10.86 | 22.67 | 340.56 |
| 026@1.0.0 | 4320 | 10.19 | 23.69 | 284.30 |
| 011@1.0.0 | 4320 | 9.26 | 17.31 | 440.42 |
| 090@1.0.0 | 4320 | 9.10 | 16.75 | 353.24 |
| 008@1.0.0 | 4320 | 8.93 | 16.89 | 340.24 |
| 017@1.0.0 | 4320 | 8.20 | 16.70 | 300.09 |
| 010@1.0.0 | 4320 | 7.88 | 16.52 | 270.10 |
| 044@1.0.0 | 4320 | 7.88 | 14.70 | 398.97 |
| 025@1.0.0 | 4320 | 7.68 | 14.63 | 451.83 |
| 030@1.0.0 | 4320 | 7.61 | 14.36 | 359.04 |
| 016@1.0.0 | 4320 | 7.61 | 15.82 | 362.17 |
| 076@1.0.0 | 4320 | 7.59 | 15.08 | 332.04 |
| 027@1.0.0 | 4320 | 7.24 | 14.04 | 344.45 |
| 045@1.0.0 | 4320 | 6.65 | 14.75 | 381.14 |
| 002@1.0.0 | 4320 | 6.25 | 12.48 | 342.87 |
| 078@1.0.0 | 4320 | 5.87 | 12.58 | 390.27 |
| 028@1.0.0 | 4320 | 5.51 | 11.87 | 278.35 |
| 083@1.0.0 | 4320 | 5.33 | 11.36 | 303.09 |
| 084@1.0.0 | 4320 | 4.93 | 10.96 | 294.54 |
| EFRuP@1.0.0 | 4320 | 3.16 | 9.35 | 53.64 |
| 091@1.0.0 | 4320 | 0.17 | 0.30 | 36.44 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 84/s | 30.8 | 0.5 | 4.8 | 79.7 | 33.8 |
| 96/s | 24.8 | 0.5 | 2.6 | 24.8 | 21.3 |

```
TMS dataprep   │████████████████████████████████████████│ 24.80 ms
event-director │▊                                       │ 0.50 ms
typology-proc  │████████████████████████████████████████│ 24.80 ms
TADProc        │██████████████████████████████████▍     │ 21.30 ms
```

Stages sum to **71.4 ms** against a **158.0 ms** mean round trip — **55 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-38-pool-bound-ceiling`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 84/s | 52.9 ms | 446.0 ms | +743 % ❌ |
| 96/s | 114.3 ms | 158.0 ms | +38 % ❌ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-41-revert-verify/metrics.json`. Raw evidence in `evidence/`.*
