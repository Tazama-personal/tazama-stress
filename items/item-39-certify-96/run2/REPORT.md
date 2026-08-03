# run2 — cert run 2: pool bound + TP perf

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **96 txn/s** (+24 vs item-37-pool-bound) |
| Lossless throughput | 96 txn/s |
| Overall completion | 100.0 % (8100/8100) |
| pacs002 rows before run | 378,469 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 84/s | 83.81 | 3780 | 3780 | 100.0 % | **71.2** | 50.1 | 188.2 | 367.4 | ✅ pass |
| 96/s | 95.80 | 4320 | 4320 | 100.0 % | **90.0** | 58.2 | 203.3 | 789.3 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["84", "96"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [71.2, 90.0]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **96 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **70.7 % busy** (29.3 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 26.77 ms
ed-1       │██████████▏                             │ 6.80 ms
tms-1      │█████████▌                              │ 6.35 ms
nats-1     │█████████▎                              │ 6.16 ms
valkey-1   │████▌                                   │ 2.99 ms
tadp-1     │████▎                                   │ 2.82 ms
rule-048-1 │██▊                                     │ 1.85 ms
rule-011-1 │██▊                                     │ 1.81 ms
rule-010-1 │██▊                                     │ 1.80 ms
rule-075-1 │██▋                                     │ 1.79 ms
rule-020-1 │██▋                                     │ 1.78 ms
rule-054-1 │██▋                                     │ 1.76 ms
rule-063-1 │██▌                                     │ 1.69 ms
rule-007-1 │██▍                                     │ 1.58 ms
…          │                                        │ 33.91 ms in 28 more
```

Total across all containers: **99.9 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **36.0 % busy** (64.0 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 59.44 ms
```

Total across all containers: **59.4 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 4320 transactions. Sum of means: **380.2 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
018@1.0.0 │████████████████████████████████████████│ 26.83 ms
020@1.0.0 │████████████████████████████████████▎   │ 24.31 ms
006@1.0.0 │██████████████████████████████████▊     │ 23.34 ms
074@1.0.0 │█████████████████████████████████▍      │ 22.43 ms
054@1.0.0 │████████████████████████████████▌       │ 21.84 ms
063@1.0.0 │███████████████████████████████▉        │ 21.34 ms
048@1.0.0 │███████████████████████████████▏        │ 20.89 ms
021@1.0.0 │█████████████████████████████▌          │ 19.78 ms
075@1.0.0 │███████████████████████▏                │ 15.52 ms
007@1.0.0 │██████████████████████▊                 │ 15.26 ms
024@1.0.0 │██████████████████▉                     │ 12.70 ms
026@1.0.0 │██████████████████▉                     │ 12.62 ms
004@1.0.0 │████████████████                        │ 10.69 ms
001@1.0.0 │███████████████▊                        │ 10.57 ms
003@1.0.0 │██████████████▍                         │ 9.65 ms
…         │                                        │ 112.37 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 018@1.0.0 | 4320 | 26.83 | 50.50 | 705.46 |
| 020@1.0.0 | 4320 | 24.31 | 46.10 | 547.94 |
| 006@1.0.0 | 4320 | 23.34 | 44.21 | 557.65 |
| 074@1.0.0 | 4320 | 22.43 | 41.34 | 480.10 |
| 054@1.0.0 | 4320 | 21.84 | 35.16 | 558.00 |
| 063@1.0.0 | 4320 | 21.34 | 39.11 | 529.62 |
| 048@1.0.0 | 4320 | 20.89 | 38.91 | 575.59 |
| 021@1.0.0 | 4320 | 19.78 | 47.69 | 441.26 |
| 075@1.0.0 | 4320 | 15.52 | 33.28 | 312.99 |
| 007@1.0.0 | 4320 | 15.26 | 19.64 | 635.24 |
| 024@1.0.0 | 4320 | 12.70 | 21.75 | 330.70 |
| 026@1.0.0 | 4320 | 12.62 | 21.56 | 342.06 |
| 004@1.0.0 | 4320 | 10.69 | 20.55 | 319.67 |
| 001@1.0.0 | 4320 | 10.57 | 21.14 | 316.50 |
| 003@1.0.0 | 4320 | 9.65 | 19.88 | 241.51 |
| 011@1.0.0 | 4320 | 8.58 | 15.32 | 343.72 |
| 017@1.0.0 | 4320 | 7.96 | 14.20 | 338.14 |
| 010@1.0.0 | 4320 | 7.70 | 14.83 | 267.26 |
| 025@1.0.0 | 4320 | 7.35 | 12.77 | 331.49 |
| 016@1.0.0 | 4320 | 7.34 | 14.29 | 273.35 |
| 076@1.0.0 | 4320 | 7.29 | 12.88 | 335.27 |
| 008@1.0.0 | 4320 | 7.28 | 14.63 | 298.18 |
| 027@1.0.0 | 4320 | 7.10 | 12.82 | 313.54 |
| 090@1.0.0 | 4320 | 7.06 | 13.66 | 366.75 |
| 045@1.0.0 | 4320 | 6.80 | 12.51 | 317.70 |
| 030@1.0.0 | 4320 | 6.61 | 12.54 | 267.93 |
| 044@1.0.0 | 4320 | 5.79 | 11.94 | 275.25 |
| 078@1.0.0 | 4320 | 4.85 | 9.94 | 315.10 |
| 028@1.0.0 | 4320 | 4.64 | 9.87 | 300.49 |
| 084@1.0.0 | 4320 | 4.63 | 9.51 | 264.46 |
| 083@1.0.0 | 4320 | 4.49 | 9.45 | 264.39 |
| 002@1.0.0 | 4320 | 4.46 | 10.01 | 290.28 |
| EFRuP@1.0.0 | 4320 | 2.31 | 6.52 | 50.81 |
| 091@1.0.0 | 4320 | 0.14 | 0.26 | 1.50 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 84/s | 12.6 | 0.5 | 1.9 | 14.1 | 16.2 |
| 96/s | 17.2 | 0.4 | 1.4 | 8.8 | 15.0 |

```
TMS dataprep   │████████████████████████████████████████│ 17.20 ms
event-director │▉                                       │ 0.40 ms
typology-proc  │████████████████████▌                   │ 8.80 ms
TADProc        │██████████████████████████████████▉     │ 15.00 ms
```

Stages sum to **41.4 ms** against a **90.0 ms** mean round trip — **54 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-37-pool-bound`

No overlapping rate stages, so no like-for-like latency comparison is possible.

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-39-certify-96/run2/metrics.json`. Raw evidence in `evidence/`.*
