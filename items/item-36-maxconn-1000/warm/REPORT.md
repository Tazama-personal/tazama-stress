# warm — max_connections 1000, warm re-run

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **60 txn/s** (+0 vs item-34-ceiling-with-tp) |
| Lossless throughput | 72 txn/s |
| Overall completion | 100.0 % (8100/8100) |
| pacs002 rows before run | 340,729 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 644 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 48/s | 47.91 | 2160 | 2160 | 100.0 % | **67.8** | 40.3 | 130.3 | 757.6 | ✅ pass |
| 60/s | 59.85 | 2700 | 2700 | 100.0 % | **140.0** | 60.0 | 743.1 | 1521.6 | ✅ pass |
| 72/s | 71.83 | 3240 | 3240 | 100.0 % | **5833.7** | 4704.4 | 13546.2 | 16291.6 | ❌ fail |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["48", "60", "72"]
    y-axis "mean round trip (ms)" 0 --> 6418
    line [67.8, 140.0, 5833.7]
    bar [200, 200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **60 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **52.0 % busy** (48.0 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 27.94 ms
nats-1     │███████████▍                            │ 7.98 ms
tms-1      │██████████▋                             │ 7.42 ms
ed-1       │██████████▌                             │ 7.31 ms
valkey-1   │██████▌                                 │ 4.57 ms
tadp-1     │████▎                                   │ 2.99 ms
rule-075-1 │██▉                                     │ 2.00 ms
rule-007-1 │██▊                                     │ 1.95 ms
rule-010-1 │██▊                                     │ 1.92 ms
rule-011-1 │██▊                                     │ 1.92 ms
rule-054-1 │██▊                                     │ 1.88 ms
rule-020-1 │██▊                                     │ 1.88 ms
rule-048-1 │██▊                                     │ 1.88 ms
rule-063-1 │██▋                                     │ 1.84 ms
…          │                                        │ 40.80 ms in 28 more
```

Total across all containers: **114.3 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **19.8 % busy** (80.2 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 51.30 ms
```

Total across all containers: **51.3 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2700 transactions. Sum of means: **253.8 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 12.86 ms
021@1.0.0 │█████████████████████████████████████▎  │ 11.96 ms
020@1.0.0 │████████████████████████████████████▎   │ 11.67 ms
063@1.0.0 │█████████████████████████████████▎      │ 10.68 ms
024@1.0.0 │████████████████████████████████▎       │ 10.37 ms
026@1.0.0 │███████████████████████████████▌        │ 10.11 ms
003@1.0.0 │██████████████████████████████▍         │ 9.76 ms
001@1.0.0 │█████████████████████████████           │ 9.33 ms
006@1.0.0 │████████████████████████████▌           │ 9.16 ms
018@1.0.0 │███████████████████████████▊            │ 8.91 ms
048@1.0.0 │███████████████████████████▌            │ 8.85 ms
054@1.0.0 │███████████████████████████             │ 8.67 ms
090@1.0.0 │██████████████████████████▏             │ 8.38 ms
074@1.0.0 │█████████████████████████▉              │ 8.33 ms
011@1.0.0 │████████████████████████▋               │ 7.93 ms
…         │                                        │ 106.86 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2700 | 12.86 | 9.44 | 1031.73 |
| 021@1.0.0 | 2700 | 11.96 | 9.85 | 801.26 |
| 020@1.0.0 | 2700 | 11.67 | 9.71 | 638.74 |
| 063@1.0.0 | 2700 | 10.68 | 8.78 | 821.45 |
| 024@1.0.0 | 2700 | 10.37 | 8.37 | 654.83 |
| 026@1.0.0 | 2700 | 10.11 | 8.68 | 566.54 |
| 003@1.0.0 | 2700 | 9.76 | 8.18 | 665.92 |
| 001@1.0.0 | 2700 | 9.33 | 7.90 | 640.68 |
| 006@1.0.0 | 2700 | 9.16 | 9.11 | 476.24 |
| 018@1.0.0 | 2700 | 8.91 | 8.88 | 647.91 |
| 048@1.0.0 | 2700 | 8.85 | 9.72 | 552.47 |
| 054@1.0.0 | 2700 | 8.67 | 9.04 | 612.48 |
| 090@1.0.0 | 2700 | 8.38 | 6.87 | 705.26 |
| 074@1.0.0 | 2700 | 8.33 | 9.09 | 443.86 |
| 011@1.0.0 | 2700 | 7.93 | 7.21 | 640.19 |
| 027@1.0.0 | 2700 | 7.63 | 6.82 | 663.20 |
| 075@1.0.0 | 2700 | 7.33 | 8.64 | 701.97 |
| 004@1.0.0 | 2700 | 7.28 | 8.32 | 481.14 |
| 008@1.0.0 | 2700 | 7.20 | 6.80 | 616.83 |
| 030@1.0.0 | 2700 | 7.11 | 6.10 | 534.30 |
| 016@1.0.0 | 2700 | 6.72 | 6.61 | 532.62 |
| 045@1.0.0 | 2700 | 6.49 | 6.23 | 455.27 |
| 025@1.0.0 | 2700 | 6.38 | 6.42 | 630.68 |
| 044@1.0.0 | 2700 | 6.11 | 6.06 | 587.12 |
| 017@1.0.0 | 2700 | 6.06 | 6.15 | 593.46 |
| 002@1.0.0 | 2700 | 5.97 | 5.29 | 809.82 |
| 010@1.0.0 | 2700 | 5.64 | 7.03 | 662.19 |
| 084@1.0.0 | 2700 | 5.58 | 4.94 | 559.23 |
| 076@1.0.0 | 2700 | 5.39 | 5.80 | 618.77 |
| 083@1.0.0 | 2700 | 5.17 | 4.94 | 646.32 |
| 028@1.0.0 | 2700 | 4.91 | 5.23 | 528.95 |
| 078@1.0.0 | 2700 | 4.18 | 5.18 | 348.23 |
| EFRuP@1.0.0 | 2700 | 1.58 | 3.67 | 16.41 |
| 091@1.0.0 | 2700 | 0.14 | 0.24 | 1.09 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 48/s | 4.1 | 0.4 | 1.1 | 3.4 | 8.1 |
| 60/s | 7.4 | 0.5 | 1.2 | 15.7 | 9.9 |
| 72/s | 14.2 | 0.5 | 40.2 | 3129.3 | 16.6 |

```
TMS dataprep   │██████████████████▉                     │ 7.40 ms
event-director │█▎                                      │ 0.50 ms
typology-proc  │████████████████████████████████████████│ 15.70 ms
TADProc        │█████████████████████████▎              │ 9.90 ms
```

Stages sum to **33.5 ms** against a **140.0 ms** mean round trip — **76 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

> ⚠ Above ~70 % unattributed with nothing saturated, the cost is usually in-process work no stage timer covers. That signature is how the APM agent was found.

## Against `item-34-ceiling-with-tp`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 48/s | 45.0 ms | 67.8 ms | +51 % ❌ |
| 60/s | 98.7 ms | 140.0 ms | +42 % ❌ |
| 72/s | 3132.9 ms | 5833.7 ms | +86 % ❌ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-36-maxconn-1000/warm/metrics.json`. Raw evidence in `evidence/`.*
