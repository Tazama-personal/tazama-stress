# run3 — cert run 3: pool bound + TP perf

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **96 txn/s** (+24 vs item-37-pool-bound) |
| Lossless throughput | 96 txn/s |
| Overall completion | 100.0 % (8100/8100) |
| pacs002 rows before run | 386,689 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 84/s | 83.84 | 3780 | 3780 | 100.0 % | **51.0** | 38.7 | 92.5 | 417.0 | ✅ pass |
| 96/s | 95.79 | 4320 | 4320 | 100.0 % | **105.5** | 60.4 | 347.4 | 708.0 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["84", "96"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [51.0, 105.5]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **96 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **71.8 % busy** (28.2 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 27.32 ms
ed-1       │██████████▌                             │ 7.21 ms
nats-1     │█████████                               │ 6.17 ms
tms-1      │█████████                               │ 6.15 ms
valkey-1   │████▍                                   │ 3.02 ms
tadp-1     │████▎                                   │ 2.88 ms
rule-048-1 │██▉                                     │ 1.98 ms
rule-011-1 │██▊                                     │ 1.92 ms
rule-020-1 │██▊                                     │ 1.87 ms
rule-010-1 │██▊                                     │ 1.84 ms
rule-075-1 │██▋                                     │ 1.82 ms
rule-054-1 │██▋                                     │ 1.81 ms
rule-063-1 │██▋                                     │ 1.78 ms
rule-007-1 │██▍                                     │ 1.65 ms
…          │                                        │ 34.82 ms in 28 more
```

Total across all containers: **102.3 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **37.2 % busy** (62.8 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 61.47 ms
```

Total across all containers: **61.5 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 4320 transactions. Sum of means: **418.5 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
063@1.0.0 │████████████████████████████████████████│ 27.55 ms
018@1.0.0 │███████████████████████████████████████▌│ 27.21 ms
021@1.0.0 │███████████████████████████████████████ │ 26.84 ms
048@1.0.0 │██████████████████████████████████████▊ │ 26.73 ms
074@1.0.0 │█████████████████████████████████████▏  │ 25.62 ms
006@1.0.0 │█████████████████████████████████▉      │ 23.35 ms
054@1.0.0 │███████████████████████████████▍        │ 21.64 ms
020@1.0.0 │███████████████████████████████▎        │ 21.57 ms
026@1.0.0 │████████████████████▊                   │ 14.33 ms
075@1.0.0 │████████████████████▍                   │ 14.04 ms
004@1.0.0 │███████████████████▋                    │ 13.51 ms
007@1.0.0 │██████████████████▊                     │ 12.91 ms
001@1.0.0 │██████████████████▏                     │ 12.52 ms
024@1.0.0 │██████████████████▏                     │ 12.47 ms
011@1.0.0 │███████████████▊                        │ 10.87 ms
…         │                                        │ 127.33 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 063@1.0.0 | 4320 | 27.55 | 60.23 | 679.61 |
| 018@1.0.0 | 4320 | 27.21 | 57.56 | 689.95 |
| 021@1.0.0 | 4320 | 26.84 | 76.14 | 634.20 |
| 048@1.0.0 | 4320 | 26.73 | 81.36 | 598.50 |
| 074@1.0.0 | 4320 | 25.62 | 75.72 | 577.42 |
| 006@1.0.0 | 4320 | 23.35 | 73.96 | 539.76 |
| 054@1.0.0 | 4320 | 21.64 | 62.69 | 508.51 |
| 020@1.0.0 | 4320 | 21.57 | 59.21 | 473.56 |
| 026@1.0.0 | 4320 | 14.33 | 22.16 | 520.85 |
| 075@1.0.0 | 4320 | 14.04 | 41.82 | 323.89 |
| 004@1.0.0 | 4320 | 13.51 | 23.33 | 388.99 |
| 007@1.0.0 | 4320 | 12.91 | 22.52 | 664.98 |
| 001@1.0.0 | 4320 | 12.52 | 21.74 | 373.40 |
| 024@1.0.0 | 4320 | 12.47 | 23.76 | 395.24 |
| 011@1.0.0 | 4320 | 10.87 | 18.67 | 442.29 |
| 003@1.0.0 | 4320 | 9.96 | 23.62 | 372.34 |
| 010@1.0.0 | 4320 | 9.62 | 17.16 | 333.35 |
| 076@1.0.0 | 4320 | 9.19 | 15.67 | 339.24 |
| 045@1.0.0 | 4320 | 9.14 | 14.89 | 440.14 |
| 008@1.0.0 | 4320 | 8.73 | 15.95 | 334.71 |
| 017@1.0.0 | 4320 | 8.36 | 16.64 | 350.34 |
| 090@1.0.0 | 4320 | 7.98 | 15.65 | 332.07 |
| 027@1.0.0 | 4320 | 7.39 | 14.82 | 318.35 |
| 030@1.0.0 | 4320 | 7.21 | 13.80 | 333.98 |
| 025@1.0.0 | 4320 | 7.04 | 13.22 | 373.90 |
| 016@1.0.0 | 4320 | 6.87 | 14.81 | 327.54 |
| 044@1.0.0 | 4320 | 6.80 | 13.13 | 296.95 |
| 078@1.0.0 | 4320 | 5.67 | 11.16 | 327.78 |
| 084@1.0.0 | 4320 | 5.46 | 10.85 | 307.58 |
| 028@1.0.0 | 4320 | 5.28 | 11.02 | 336.26 |
| 083@1.0.0 | 4320 | 5.24 | 9.82 | 312.86 |
| 002@1.0.0 | 4320 | 4.86 | 10.68 | 314.67 |
| EFRuP@1.0.0 | 4320 | 2.41 | 7.06 | 47.70 |
| 091@1.0.0 | 4320 | 0.14 | 0.27 | 3.39 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 84/s | 9.6 | 0.5 | 1.4 | 7.2 | 11.4 |
| 96/s | 24.2 | 0.5 | 1.5 | 11.3 | 17.6 |

```
TMS dataprep   │████████████████████████████████████████│ 24.20 ms
event-director │▉                                       │ 0.50 ms
typology-proc  │██████████████████▋                     │ 11.30 ms
TADProc        │█████████████████████████████▏          │ 17.60 ms
```

Stages sum to **53.6 ms** against a **105.5 ms** mean round trip — **49 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-37-pool-bound`

No overlapping rate stages, so no like-for-like latency comparison is possible.

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-39-certify-96/run3/metrics.json`. Raw evidence in `evidence/`.*
