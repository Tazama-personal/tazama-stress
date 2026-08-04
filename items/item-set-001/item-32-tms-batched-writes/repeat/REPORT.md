# repeat — TMS batched writes, repeat run (warm)

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **48 txn/s** (+0 vs item-31-lowrate-probe) |
| Lossless throughput | 48 txn/s |
| Overall completion | 100.0 % (3240/3240) |
| pacs002 rows before run | 304,559 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 86 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 23.96 | 1080 | 1080 | 100.0 % | **35.8** | 32.1 | 52.7 | 111.7 | ✅ pass |
| 48/s | 47.93 | 2160 | 2160 | 100.0 % | **47.8** | 30.4 | 78.8 | 546.5 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["24", "48"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [35.8, 47.8]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **48 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **46.7 % busy** (53.3 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 42.19 ms
tms-1      │████████▋                               │ 9.04 ms
nats-1     │███████▋                                │ 8.07 ms
ed-1       │██████▉                                 │ 7.21 ms
valkey-1   │████▉                                   │ 5.18 ms
tadp-1     │███▏                                    │ 3.24 ms
rule-007-1 │█▉                                      │ 2.03 ms
rule-076-1 │█▉                                      │ 1.96 ms
rule-011-1 │█▊                                      │ 1.89 ms
rule-010-1 │█▊                                      │ 1.87 ms
rule-020-1 │█▊                                      │ 1.87 ms
rule-048-1 │█▊                                      │ 1.87 ms
rule-075-1 │█▊                                      │ 1.82 ms
rule-063-1 │█▊                                      │ 1.80 ms
…          │                                        │ 42.59 ms in 28 more
```

Total across all containers: **132.6 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **16.5 % busy** (83.5 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 48.70 ms
```

Total across all containers: **48.7 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2160 transactions. Sum of means: **170.4 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 9.65 ms
021@1.0.0 │█████████████████████████████▎          │ 7.06 ms
020@1.0.0 │████████████████████████████▉           │ 6.97 ms
018@1.0.0 │████████████████████████████▍           │ 6.83 ms
006@1.0.0 │████████████████████████████▎           │ 6.83 ms
063@1.0.0 │███████████████████████████▊            │ 6.70 ms
074@1.0.0 │███████████████████████████▋            │ 6.66 ms
048@1.0.0 │██████████████████████████▋             │ 6.43 ms
026@1.0.0 │██████████████████████████              │ 6.28 ms
024@1.0.0 │█████████████████████████▌              │ 6.16 ms
054@1.0.0 │█████████████████████████▏              │ 6.07 ms
003@1.0.0 │████████████████████████▌               │ 5.91 ms
075@1.0.0 │██████████████████████▍                 │ 5.40 ms
008@1.0.0 │█████████████████████▍                  │ 5.15 ms
027@1.0.0 │█████████████████████▏                  │ 5.10 ms
…         │                                        │ 73.28 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2160 | 9.65 | 9.06 | 642.78 |
| 021@1.0.0 | 2160 | 7.06 | 9.29 | 474.61 |
| 020@1.0.0 | 2160 | 6.97 | 8.95 | 418.34 |
| 018@1.0.0 | 2160 | 6.83 | 8.88 | 444.89 |
| 006@1.0.0 | 2160 | 6.83 | 8.55 | 540.55 |
| 063@1.0.0 | 2160 | 6.70 | 8.18 | 517.33 |
| 074@1.0.0 | 2160 | 6.66 | 8.48 | 439.67 |
| 048@1.0.0 | 2160 | 6.43 | 9.27 | 414.84 |
| 026@1.0.0 | 2160 | 6.28 | 8.51 | 503.14 |
| 024@1.0.0 | 2160 | 6.16 | 8.38 | 562.01 |
| 054@1.0.0 | 2160 | 6.07 | 8.40 | 494.25 |
| 003@1.0.0 | 2160 | 5.91 | 7.90 | 441.77 |
| 075@1.0.0 | 2160 | 5.40 | 7.63 | 441.58 |
| 008@1.0.0 | 2160 | 5.15 | 6.45 | 455.81 |
| 027@1.0.0 | 2160 | 5.10 | 6.80 | 523.88 |
| 030@1.0.0 | 2160 | 5.06 | 6.12 | 463.44 |
| 090@1.0.0 | 2160 | 5.00 | 6.94 | 450.73 |
| 045@1.0.0 | 2160 | 4.95 | 5.85 | 488.26 |
| 076@1.0.0 | 2160 | 4.95 | 5.99 | 471.15 |
| 011@1.0.0 | 2160 | 4.87 | 6.86 | 502.60 |
| 010@1.0.0 | 2160 | 4.82 | 6.76 | 494.02 |
| 017@1.0.0 | 2160 | 4.55 | 5.87 | 463.36 |
| 004@1.0.0 | 2160 | 4.45 | 7.77 | 107.45 |
| 001@1.0.0 | 2160 | 4.39 | 7.38 | 227.65 |
| 016@1.0.0 | 2160 | 4.29 | 6.33 | 460.87 |
| 025@1.0.0 | 2160 | 3.91 | 6.53 | 183.27 |
| 084@1.0.0 | 2160 | 3.69 | 5.17 | 367.50 |
| 044@1.0.0 | 2160 | 3.62 | 5.94 | 207.43 |
| 078@1.0.0 | 2160 | 3.49 | 5.66 | 325.79 |
| 083@1.0.0 | 2160 | 3.48 | 5.09 | 418.00 |
| 028@1.0.0 | 2160 | 3.10 | 5.16 | 128.90 |
| 002@1.0.0 | 2160 | 2.91 | 5.03 | 174.68 |
| EFRuP@1.0.0 | 2160 | 1.61 | 3.79 | 56.49 |
| 091@1.0.0 | 2160 | 0.14 | 0.23 | 3.26 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 4.6 | 0.5 | 1.5 | 3.5 | 4.4 |
| 48/s | 6.0 | 0.4 | 1.2 | 4.6 | 8.1 |

```
TMS dataprep   │█████████████████████████████▋          │ 6.00 ms
event-director │██                                      │ 0.40 ms
typology-proc  │██████████████████████▊                 │ 4.60 ms
TADProc        │████████████████████████████████████████│ 8.10 ms
```

Stages sum to **19.1 ms** against a **47.8 ms** mean round trip — **60 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-31-lowrate-probe`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 24/s | 33.4 ms | 35.8 ms | +7 % ❌ |
| 48/s | 50.5 ms | 47.8 ms | -5 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-32-tms-batched-writes/repeat/metrics.json`. Raw evidence in `evidence/`.*
