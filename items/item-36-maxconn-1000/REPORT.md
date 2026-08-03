# item-36-maxconn-1000 — max_connections 600 -> 1000, TP perf build

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **60 txn/s** (+0 vs item-34-ceiling-with-tp) |
| Lossless throughput | 72 txn/s |
| Overall completion | 100.0 % (8100/8100) |
| pacs002 rows before run | 332,509 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 644 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 48/s | 47.88 | 2160 | 2160 | 100.0 % | **70.2** | 40.4 | 135.9 | 754.0 | ✅ pass |
| 60/s | 59.89 | 2700 | 2700 | 100.0 % | **146.6** | 55.0 | 961.7 | 1693.1 | ✅ pass |
| 72/s | 71.89 | 3240 | 3240 | 100.0 % | **2525.8** | 2521.9 | 5588.1 | 5853.1 | ❌ fail |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["48", "60", "72"]
    y-axis "mean round trip (ms)" 0 --> 2779
    line [70.2, 146.6, 2525.8]
    bar [200, 200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **60 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **52.2 % busy** (47.8 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 28.65 ms
nats-1     │███████████                             │ 7.88 ms
tms-1      │██████████▎                             │ 7.36 ms
ed-1       │██████████▎                             │ 7.30 ms
valkey-1   │██████▎                                 │ 4.45 ms
tadp-1     │████▍                                   │ 3.09 ms
rule-007-1 │██▊                                     │ 1.96 ms
rule-011-1 │██▊                                     │ 1.96 ms
rule-010-1 │██▋                                     │ 1.92 ms
rule-075-1 │██▋                                     │ 1.92 ms
rule-020-1 │██▋                                     │ 1.90 ms
rule-063-1 │██▋                                     │ 1.86 ms
rule-054-1 │██▋                                     │ 1.86 ms
rule-048-1 │██▋                                     │ 1.85 ms
…          │                                        │ 40.87 ms in 28 more
```

Total across all containers: **114.8 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **19.8 % busy** (80.2 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 51.20 ms
```

Total across all containers: **51.2 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2700 transactions. Sum of means: **171.9 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 9.92 ms
020@1.0.0 │████████████████████████████            │ 6.94 ms
048@1.0.0 │███████████████████████████▎            │ 6.75 ms
063@1.0.0 │███████████████████████████▎            │ 6.75 ms
021@1.0.0 │██████████████████████████▉             │ 6.66 ms
024@1.0.0 │████████████████████████▋               │ 6.12 ms
074@1.0.0 │████████████████████████▌               │ 6.06 ms
054@1.0.0 │████████████████████████▎               │ 6.01 ms
026@1.0.0 │███████████████████████▋                │ 5.86 ms
075@1.0.0 │███████████████████████▌                │ 5.82 ms
006@1.0.0 │███████████████████████▍                │ 5.81 ms
018@1.0.0 │██████████████████████▉                 │ 5.66 ms
011@1.0.0 │██████████████████████▋                 │ 5.62 ms
004@1.0.0 │██████████████████████▍                 │ 5.56 ms
003@1.0.0 │█████████████████████▊                  │ 5.38 ms
…         │                                        │ 77.00 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2700 | 9.92 | 9.50 | 698.18 |
| 020@1.0.0 | 2700 | 6.94 | 9.22 | 409.16 |
| 048@1.0.0 | 2700 | 6.75 | 9.05 | 465.38 |
| 063@1.0.0 | 2700 | 6.75 | 8.41 | 445.47 |
| 021@1.0.0 | 2700 | 6.66 | 9.11 | 439.34 |
| 024@1.0.0 | 2700 | 6.12 | 8.04 | 544.39 |
| 074@1.0.0 | 2700 | 6.06 | 8.61 | 375.96 |
| 054@1.0.0 | 2700 | 6.01 | 8.42 | 473.78 |
| 026@1.0.0 | 2700 | 5.86 | 7.63 | 437.41 |
| 075@1.0.0 | 2700 | 5.82 | 8.24 | 429.13 |
| 006@1.0.0 | 2700 | 5.81 | 8.65 | 342.61 |
| 018@1.0.0 | 2700 | 5.66 | 8.53 | 511.86 |
| 011@1.0.0 | 2700 | 5.62 | 7.03 | 455.47 |
| 004@1.0.0 | 2700 | 5.56 | 7.78 | 472.45 |
| 003@1.0.0 | 2700 | 5.38 | 7.84 | 439.71 |
| 001@1.0.0 | 2700 | 5.31 | 7.73 | 475.00 |
| 010@1.0.0 | 2700 | 5.20 | 6.58 | 499.95 |
| 090@1.0.0 | 2700 | 4.97 | 6.50 | 437.27 |
| 025@1.0.0 | 2700 | 4.86 | 6.22 | 589.30 |
| 076@1.0.0 | 2700 | 4.84 | 5.86 | 448.63 |
| 045@1.0.0 | 2700 | 4.77 | 5.96 | 530.32 |
| 016@1.0.0 | 2700 | 4.68 | 5.99 | 461.76 |
| 027@1.0.0 | 2700 | 4.64 | 6.41 | 433.31 |
| 030@1.0.0 | 2700 | 4.40 | 5.86 | 441.42 |
| 044@1.0.0 | 2700 | 4.32 | 5.81 | 425.89 |
| 083@1.0.0 | 2700 | 4.30 | 5.16 | 568.93 |
| 028@1.0.0 | 2700 | 4.18 | 5.27 | 441.00 |
| 017@1.0.0 | 2700 | 4.14 | 5.96 | 415.72 |
| 008@1.0.0 | 2700 | 4.00 | 6.14 | 450.82 |
| 084@1.0.0 | 2700 | 3.96 | 4.90 | 431.30 |
| 002@1.0.0 | 2700 | 3.45 | 5.04 | 457.72 |
| 078@1.0.0 | 2700 | 3.28 | 4.97 | 341.02 |
| EFRuP@1.0.0 | 2700 | 1.55 | 3.62 | 16.79 |
| 091@1.0.0 | 2700 | 0.15 | 0.25 | 1.86 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 48/s | 7.0 | 0.4 | 1.1 | 3.7 | 8.3 |
| 60/s | 7.6 | 0.5 | 1.2 | 16.1 | 9.5 |
| 72/s | 11.2 | 0.5 | 22.2 | 55.3 | 16.3 |

```
TMS dataprep   │██████████████████▉                     │ 7.60 ms
event-director │█▎                                      │ 0.50 ms
typology-proc  │████████████████████████████████████████│ 16.10 ms
TADProc        │███████████████████████▋                │ 9.50 ms
```

Stages sum to **33.7 ms** against a **146.6 ms** mean round trip — **77 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

> ⚠ Above ~70 % unattributed with nothing saturated, the cost is usually in-process work no stage timer covers. That signature is how the APM agent was found.

## Against `item-34-ceiling-with-tp`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 48/s | 45.0 ms | 70.2 ms | +56 % ❌ |
| 60/s | 98.7 ms | 146.6 ms | +49 % ❌ |
| 72/s | 3132.9 ms | 2525.8 ms | -19 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-36-maxconn-1000/metrics.json`. Raw evidence in `evidence/`.*
