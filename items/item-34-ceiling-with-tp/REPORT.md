# item-34-ceiling-with-tp — ceiling probe with TP SCARD gate

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **60 txn/s** (+12 vs item-35-stock-tp-at-60) |
| Lossless throughput | 60 txn/s |
| Overall completion | 99.6 % (8069/8100) |
| pacs002 rows before run | 314,839 |
| Valkey fan-in leaks | 31 |
| Postgres "too many clients" | 48 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 48/s | 47.89 | 2160 | 2160 | 100.0 % | **45.0** | 33.6 | 70.0 | 442.1 | ✅ pass |
| 60/s | 59.87 | 2700 | 2700 | 100.0 % | **98.7** | 43.8 | 412.5 | 1077.3 | ✅ pass |
| 72/s | 70.88 | 3240 | 3209 | 99.0 % | **3132.9** | 1446.7 | 9059.2 | 12969.9 | ❌ fail |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["48", "60", "72"]
    y-axis "mean round trip (ms)" 0 --> 3447
    line [45.0, 98.7, 3132.9]
    bar [200, 200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **60 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **59.2 % busy** (40.8 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 38.29 ms
ed-1       │████████▊                               │ 8.38 ms
nats-1     │████████▍                               │ 8.01 ms
tms-1      │███████▉                                │ 7.55 ms
valkey-1   │█████                                   │ 4.74 ms
tadp-1     │███▉                                    │ 3.65 ms
rule-048-1 │██▍                                     │ 2.27 ms
rule-020-1 │██▎                                     │ 2.21 ms
rule-007-1 │██▎                                     │ 2.20 ms
rule-010-1 │██▎                                     │ 2.20 ms
rule-075-1 │██▎                                     │ 2.17 ms
rule-054-1 │██▎                                     │ 2.17 ms
rule-011-1 │██▎                                     │ 2.16 ms
rule-063-1 │██▎                                     │ 2.12 ms
…          │                                        │ 46.84 ms in 28 more
```

Total across all containers: **135.0 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **24.6 % busy** (75.4 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 65.46 ms
```

Total across all containers: **65.5 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2700 transactions. Sum of means: **395.3 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
020@1.0.0 │████████████████████████████████████████│ 22.44 ms
021@1.0.0 │████████████████████████████████████▌   │ 20.51 ms
048@1.0.0 │███████████████████████████████████▉    │ 20.13 ms
006@1.0.0 │██████████████████████████████████▊     │ 19.52 ms
018@1.0.0 │█████████████████████████████████▉      │ 19.02 ms
063@1.0.0 │█████████████████████████████████▎      │ 18.64 ms
054@1.0.0 │█████████████████████████████████▏      │ 18.56 ms
007@1.0.0 │██████████████████████████████▉         │ 17.29 ms
074@1.0.0 │█████████████████████████████▍          │ 16.45 ms
024@1.0.0 │██████████████████████████▊             │ 14.97 ms
004@1.0.0 │██████████████████████████              │ 14.60 ms
075@1.0.0 │█████████████████████████▍              │ 14.20 ms
026@1.0.0 │██████████████████████▊                 │ 12.73 ms
003@1.0.0 │█████████████████████▌                  │ 12.06 ms
001@1.0.0 │████████████████████▍                   │ 11.45 ms
…         │                                        │ 142.73 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 020@1.0.0 | 2700 | 22.44 | 79.02 | 1265.95 |
| 021@1.0.0 | 2700 | 20.51 | 73.78 | 999.90 |
| 048@1.0.0 | 2700 | 20.13 | 77.30 | 1233.79 |
| 006@1.0.0 | 2700 | 19.52 | 75.09 | 849.41 |
| 018@1.0.0 | 2700 | 19.02 | 61.69 | 1136.89 |
| 063@1.0.0 | 2700 | 18.64 | 62.64 | 1102.11 |
| 054@1.0.0 | 2700 | 18.56 | 70.81 | 1081.31 |
| 007@1.0.0 | 2700 | 17.29 | 29.96 | 1119.88 |
| 074@1.0.0 | 2700 | 16.45 | 51.69 | 958.82 |
| 024@1.0.0 | 2700 | 14.97 | 38.07 | 1242.99 |
| 004@1.0.0 | 2700 | 14.60 | 34.27 | 1222.36 |
| 075@1.0.0 | 2700 | 14.20 | 33.98 | 1253.80 |
| 026@1.0.0 | 2700 | 12.73 | 28.82 | 865.98 |
| 003@1.0.0 | 2700 | 12.06 | 31.69 | 926.13 |
| 001@1.0.0 | 2700 | 11.45 | 30.26 | 956.53 |
| 017@1.0.0 | 2700 | 10.18 | 17.57 | 961.14 |
| 010@1.0.0 | 2700 | 9.76 | 18.50 | 1037.73 |
| 090@1.0.0 | 2700 | 9.69 | 16.30 | 996.90 |
| 045@1.0.0 | 2700 | 9.51 | 17.37 | 1336.61 |
| 076@1.0.0 | 2700 | 9.13 | 18.04 | 945.33 |
| 011@1.0.0 | 2700 | 8.79 | 17.38 | 924.65 |
| 030@1.0.0 | 2700 | 8.75 | 17.69 | 1005.02 |
| 008@1.0.0 | 2700 | 8.63 | 16.93 | 1056.30 |
| 016@1.0.0 | 2700 | 8.54 | 17.46 | 746.56 |
| 025@1.0.0 | 2700 | 8.12 | 14.82 | 897.17 |
| 044@1.0.0 | 2700 | 8.09 | 14.66 | 1008.14 |
| 027@1.0.0 | 2700 | 8.02 | 14.66 | 929.25 |
| 002@1.0.0 | 2700 | 6.95 | 11.22 | 890.74 |
| 078@1.0.0 | 2700 | 6.93 | 12.30 | 879.36 |
| 084@1.0.0 | 2700 | 6.88 | 10.51 | 998.08 |
| 083@1.0.0 | 2700 | 6.61 | 11.10 | 823.18 |
| 028@1.0.0 | 2700 | 5.92 | 10.81 | 950.29 |
| EFRuP@1.0.0 | 2700 | 2.08 | 5.69 | 30.35 |
| 091@1.0.0 | 2700 | 0.16 | 0.28 | 2.19 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 48/s | 8.4 | 0.5 | 1.8 | 4.8 | 11.1 |
| 60/s | 23.6 | 0.5 | 1.8 | 7.1 | 12.4 |
| 72/s | 129.4 | 0.5 | 1.9 | 27.8 | 21.9 |

```
TMS dataprep   │████████████████████████████████████████│ 23.60 ms
event-director │▉                                       │ 0.50 ms
typology-proc  │████████████                            │ 7.10 ms
TADProc        │█████████████████████                   │ 12.40 ms
```

Stages sum to **43.6 ms** against a **98.7 ms** mean round trip — **56 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-35-stock-tp-at-60`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 48/s | 57.9 ms | 45.0 ms | -22 % ✅ |
| 60/s | 41.2 ms | 98.7 ms | +140 % ❌ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-34-ceiling-with-tp/metrics.json`. Raw evidence in `evidence/`.*
