# item-37-pool-bound — pg pool max 10 -> 4 per pool (max_conn back at 600)

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **72 txn/s** (+12 vs item-34-ceiling-with-tp) |
| Lossless throughput | 72 txn/s |
| Overall completion | 100.0 % (8100/8100) |
| pacs002 rows before run | 348,949 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 644 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 48/s | 47.91 | 2160 | 2160 | 100.0 % | **37.0** | 28.9 | 55.8 | 242.8 | ✅ pass |
| 60/s | 59.89 | 2700 | 2700 | 100.0 % | **44.7** | 35.4 | 66.1 | 313.7 | ✅ pass |
| 72/s | 71.83 | 3240 | 3240 | 100.0 % | **67.1** | 40.0 | 100.3 | 985.8 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["48", "60", "72"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [37.0, 44.7, 67.1]
    bar [200, 200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **72 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **63.1 % busy** (36.9 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 31.27 ms
ed-1       │█████████▌                              │ 7.47 ms
nats-1     │█████████▌                              │ 7.40 ms
tms-1      │████████▉                               │ 6.91 ms
valkey-1   │█████                                   │ 3.86 ms
tadp-1     │████▌                                   │ 3.56 ms
rule-010-1 │██▉                                     │ 2.24 ms
rule-048-1 │██▉                                     │ 2.24 ms
rule-011-1 │██▉                                     │ 2.21 ms
rule-020-1 │██▉                                     │ 2.20 ms
rule-054-1 │██▊                                     │ 2.14 ms
rule-075-1 │██▊                                     │ 2.11 ms
rule-063-1 │██▋                                     │ 2.03 ms
rule-007-1 │██▍                                     │ 1.90 ms
…          │                                        │ 41.09 ms in 28 more
```

Total across all containers: **118.6 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **27.6 % busy** (72.4 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 61.24 ms
```

Total across all containers: **61.2 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 3240 transactions. Sum of means: **387.8 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
063@1.0.0 │████████████████████████████████████████│ 21.36 ms
018@1.0.0 │██████████████████████████████████████▌ │ 20.57 ms
020@1.0.0 │██████████████████████████████████████▌ │ 20.56 ms
006@1.0.0 │████████████████████████████████████▌   │ 19.52 ms
074@1.0.0 │████████████████████████████████████▍   │ 19.43 ms
075@1.0.0 │██████████████████████████████████▍     │ 18.33 ms
017@1.0.0 │█████████████████████████████▍          │ 15.70 ms
011@1.0.0 │███████████████████████████▍            │ 14.65 ms
007@1.0.0 │██████████████████████████              │ 13.86 ms
044@1.0.0 │█████████████████████████▋              │ 13.71 ms
016@1.0.0 │█████████████████████████▌              │ 13.60 ms
048@1.0.0 │█████████████████████████▎              │ 13.48 ms
025@1.0.0 │████████████████████████▌               │ 13.08 ms
010@1.0.0 │████████████████████████▎               │ 12.98 ms
024@1.0.0 │██████████████████████▊                 │ 12.18 ms
…         │                                        │ 144.75 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 063@1.0.0 | 3240 | 21.36 | 17.67 | 923.77 |
| 018@1.0.0 | 3240 | 20.57 | 16.87 | 972.62 |
| 020@1.0.0 | 3240 | 20.56 | 18.20 | 891.14 |
| 006@1.0.0 | 3240 | 19.52 | 17.73 | 861.85 |
| 074@1.0.0 | 3240 | 19.43 | 17.98 | 700.95 |
| 075@1.0.0 | 3240 | 18.33 | 16.47 | 743.24 |
| 017@1.0.0 | 3240 | 15.70 | 11.39 | 870.72 |
| 011@1.0.0 | 3240 | 14.65 | 12.19 | 806.73 |
| 007@1.0.0 | 3240 | 13.86 | 15.65 | 692.01 |
| 044@1.0.0 | 3240 | 13.71 | 10.44 | 869.65 |
| 016@1.0.0 | 3240 | 13.60 | 11.15 | 788.29 |
| 048@1.0.0 | 3240 | 13.48 | 17.04 | 400.76 |
| 025@1.0.0 | 3240 | 13.08 | 10.49 | 791.59 |
| 010@1.0.0 | 3240 | 12.98 | 12.51 | 725.60 |
| 024@1.0.0 | 3240 | 12.18 | 13.13 | 660.99 |
| 054@1.0.0 | 3240 | 11.44 | 16.03 | 404.12 |
| 090@1.0.0 | 3240 | 11.05 | 10.44 | 539.51 |
| 021@1.0.0 | 3240 | 10.66 | 16.27 | 469.72 |
| 028@1.0.0 | 3240 | 10.51 | 8.90 | 701.21 |
| 004@1.0.0 | 3240 | 9.88 | 12.87 | 618.03 |
| 003@1.0.0 | 3240 | 9.86 | 13.11 | 530.91 |
| 027@1.0.0 | 3240 | 8.80 | 10.41 | 589.43 |
| 001@1.0.0 | 3240 | 8.49 | 12.53 | 447.72 |
| 076@1.0.0 | 3240 | 7.97 | 10.27 | 449.81 |
| 045@1.0.0 | 3240 | 7.76 | 9.85 | 492.08 |
| 026@1.0.0 | 3240 | 7.67 | 12.26 | 371.62 |
| 083@1.0.0 | 3240 | 7.45 | 8.23 | 542.84 |
| 002@1.0.0 | 3240 | 7.00 | 8.55 | 531.84 |
| 030@1.0.0 | 3240 | 6.93 | 9.33 | 535.92 |
| 008@1.0.0 | 3240 | 6.18 | 10.52 | 311.48 |
| 078@1.0.0 | 3240 | 5.32 | 8.43 | 336.43 |
| 084@1.0.0 | 3240 | 5.24 | 7.82 | 336.57 |
| EFRuP@1.0.0 | 3240 | 1.69 | 4.33 | 76.30 |
| 091@1.0.0 | 3240 | 0.86 | 0.27 | 269.13 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 48/s | 6.7 | 0.5 | 1.5 | 4.7 | 8.6 |
| 60/s | 9.3 | 0.5 | 1.6 | 4.5 | 10.5 |
| 72/s | 12.4 | 0.5 | 1.3 | 5.6 | 10.8 |

```
TMS dataprep   │████████████████████████████████████████│ 12.40 ms
event-director │█▋                                      │ 0.50 ms
typology-proc  │██████████████████▏                     │ 5.60 ms
TADProc        │██████████████████████████████████▉     │ 10.80 ms
```

Stages sum to **29.3 ms** against a **67.1 ms** mean round trip — **56 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-34-ceiling-with-tp`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 48/s | 45.0 ms | 37.0 ms | -18 % ✅ |
| 60/s | 98.7 ms | 44.7 ms | -55 % ✅ |
| 72/s | 3132.9 ms | 67.1 ms | -98 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-37-pool-bound/metrics.json`. Raw evidence in `evidence/`.*
