# item-32-tms-batched-writes — TMS: collapse independent DB round trips

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **48 txn/s** (+0 vs item-31-lowrate-probe) |
| Lossless throughput | 48 txn/s |
| Overall completion | 100.0 % (3240/3240) |
| pacs002 rows before run | 301,199 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 86 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 23.97 | 1080 | 1080 | 100.0 % | **33.9** | 30.6 | 44.8 | 84.5 | ✅ pass |
| 48/s | 47.94 | 2160 | 2160 | 100.0 % | **54.8** | 38.5 | 77.4 | 580.6 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["24", "48"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [33.9, 54.8]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **48 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **52.9 % busy** (47.1 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 47.08 ms
tms-1      │████████▍                               │ 9.81 ms
ed-1       │███████▋                                │ 9.01 ms
nats-1     │███████▋                                │ 8.92 ms
valkey-1   │█████                                   │ 5.82 ms
tadp-1     │███▏                                    │ 3.69 ms
rule-007-1 │██                                      │ 2.41 ms
rule-010-1 │█▉                                      │ 2.22 ms
rule-020-1 │█▉                                      │ 2.22 ms
rule-011-1 │█▉                                      │ 2.21 ms
rule-048-1 │█▉                                      │ 2.19 ms
rule-075-1 │█▉                                      │ 2.16 ms
rule-054-1 │█▉                                      │ 2.15 ms
rule-063-1 │█▊                                      │ 2.10 ms
…          │                                        │ 49.67 ms in 28 more
```

Total across all containers: **151.7 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **14.1 % busy** (85.9 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 44.64 ms
```

Total across all containers: **44.6 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2160 transactions. Sum of means: **152.5 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 7.74 ms
020@1.0.0 │██████████████████████████████▏         │ 5.82 ms
024@1.0.0 │█████████████████████████████▊          │ 5.76 ms
026@1.0.0 │█████████████████████████████▌          │ 5.70 ms
021@1.0.0 │█████████████████████████████▍          │ 5.69 ms
048@1.0.0 │█████████████████████████████▎          │ 5.66 ms
018@1.0.0 │█████████████████████████████▏          │ 5.63 ms
006@1.0.0 │█████████████████████████████           │ 5.61 ms
063@1.0.0 │████████████████████████████▉           │ 5.59 ms
054@1.0.0 │███████████████████████████▉            │ 5.39 ms
074@1.0.0 │██████████████████████████▋             │ 5.15 ms
075@1.0.0 │██████████████████████████▋             │ 5.14 ms
003@1.0.0 │██████████████████████████▎             │ 5.08 ms
004@1.0.0 │██████████████████████████▏             │ 5.05 ms
025@1.0.0 │█████████████████████████▋              │ 4.96 ms
…         │                                        │ 68.49 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2160 | 7.74 | 9.53 | 420.01 |
| 020@1.0.0 | 2160 | 5.82 | 8.33 | 362.94 |
| 024@1.0.0 | 2160 | 5.76 | 7.67 | 439.53 |
| 026@1.0.0 | 2160 | 5.70 | 7.77 | 370.55 |
| 021@1.0.0 | 2160 | 5.69 | 8.45 | 254.50 |
| 048@1.0.0 | 2160 | 5.66 | 8.05 | 367.87 |
| 018@1.0.0 | 2160 | 5.63 | 7.67 | 324.33 |
| 006@1.0.0 | 2160 | 5.61 | 8.32 | 399.33 |
| 063@1.0.0 | 2160 | 5.59 | 7.44 | 336.03 |
| 054@1.0.0 | 2160 | 5.39 | 8.21 | 433.18 |
| 074@1.0.0 | 2160 | 5.15 | 7.76 | 162.54 |
| 075@1.0.0 | 2160 | 5.14 | 7.52 | 373.61 |
| 003@1.0.0 | 2160 | 5.08 | 7.59 | 342.48 |
| 004@1.0.0 | 2160 | 5.05 | 7.57 | 288.42 |
| 025@1.0.0 | 2160 | 4.96 | 6.70 | 342.80 |
| 001@1.0.0 | 2160 | 4.63 | 7.19 | 265.47 |
| 010@1.0.0 | 2160 | 4.61 | 6.86 | 300.85 |
| 011@1.0.0 | 2160 | 4.37 | 6.96 | 306.35 |
| 090@1.0.0 | 2160 | 4.33 | 6.69 | 369.24 |
| 016@1.0.0 | 2160 | 4.30 | 6.23 | 452.99 |
| 027@1.0.0 | 2160 | 4.19 | 6.65 | 318.61 |
| 045@1.0.0 | 2160 | 4.08 | 6.20 | 401.06 |
| 017@1.0.0 | 2160 | 3.97 | 6.41 | 397.35 |
| 008@1.0.0 | 2160 | 3.90 | 6.52 | 327.07 |
| 076@1.0.0 | 2160 | 3.87 | 5.79 | 406.22 |
| 030@1.0.0 | 2160 | 3.73 | 6.26 | 376.76 |
| 044@1.0.0 | 2160 | 3.59 | 5.89 | 180.51 |
| 002@1.0.0 | 2160 | 3.54 | 6.01 | 332.47 |
| 083@1.0.0 | 2160 | 3.39 | 5.07 | 287.55 |
| 078@1.0.0 | 2160 | 3.38 | 5.31 | 373.15 |
| 028@1.0.0 | 2160 | 3.24 | 5.67 | 264.94 |
| 084@1.0.0 | 2160 | 3.02 | 5.21 | 271.22 |
| EFRuP@1.0.0 | 2160 | 2.17 | 5.52 | 37.22 |
| 091@1.0.0 | 2160 | 0.17 | 0.29 | 4.81 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 4.4 | 0.5 | 1.5 | 3.4 | 4.4 |
| 48/s | 7.9 | 0.5 | 1.7 | 4.8 | 10.7 |

```
TMS dataprep   │█████████████████████████████▌          │ 7.90 ms
event-director │█▉                                      │ 0.50 ms
typology-proc  │██████████████████                      │ 4.80 ms
TADProc        │████████████████████████████████████████│ 10.70 ms
```

Stages sum to **23.9 ms** against a **54.8 ms** mean round trip — **56 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-31-lowrate-probe`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 24/s | 33.4 ms | 33.9 ms | +1 % · |
| 48/s | 50.5 ms | 54.8 ms | +9 % ❌ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-32-tms-batched-writes/metrics.json`. Raw evidence in `evidence/`.*
