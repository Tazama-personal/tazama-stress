# repeat — TP SCARD gate, repeat run

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **48 txn/s** (+0 vs item-31-lowrate-probe) |
| Lossless throughput | 48 txn/s |
| Overall completion | 100.0 % (3240/3240) |
| pacs002 rows before run | 311,479 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 23.95 | 1080 | 1080 | 100.0 % | **29.4** | 26.6 | 43.7 | 62.9 | ✅ pass |
| 48/s | 47.92 | 2160 | 2160 | 100.0 % | **40.6** | 32.6 | 61.9 | 246.2 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["24", "48"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [29.4, 40.6]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **48 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **49.4 % busy** (50.6 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 37.85 ms
tms-1      │██████████▉                             │ 10.28 ms
ed-1       │█████████▋                              │ 9.05 ms
nats-1     │█████████                               │ 8.54 ms
valkey-1   │█████▌                                  │ 5.24 ms
tadp-1     │███▊                                    │ 3.60 ms
rule-048-1 │██▊                                     │ 2.64 ms
rule-007-1 │██▍                                     │ 2.27 ms
rule-010-1 │██▍                                     │ 2.22 ms
rule-020-1 │██▎                                     │ 2.16 ms
rule-075-1 │██▎                                     │ 2.14 ms
rule-078-1 │██▎                                     │ 2.14 ms
rule-011-1 │██▎                                     │ 2.12 ms
rule-030-1 │██▎                                     │ 2.10 ms
…          │                                        │ 49.10 ms in 28 more
```

Total across all containers: **141.5 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **15.8 % busy** (84.2 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 50.84 ms
```

Total across all containers: **50.8 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2160 transactions. Sum of means: **171.1 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 7.88 ms
020@1.0.0 │██████████████████████████████████████▍ │ 7.56 ms
021@1.0.0 │█████████████████████████████████▌      │ 6.61 ms
063@1.0.0 │████████████████████████████████▉       │ 6.48 ms
048@1.0.0 │████████████████████████████████▋       │ 6.44 ms
074@1.0.0 │████████████████████████████████▍       │ 6.38 ms
006@1.0.0 │███████████████████████████████▌        │ 6.21 ms
075@1.0.0 │███████████████████████████████▎        │ 6.17 ms
026@1.0.0 │███████████████████████████████         │ 6.10 ms
001@1.0.0 │██████████████████████████████▋         │ 6.04 ms
018@1.0.0 │██████████████████████████████▎         │ 5.96 ms
024@1.0.0 │████████████████████████████▋           │ 5.63 ms
011@1.0.0 │████████████████████████████            │ 5.52 ms
054@1.0.0 │███████████████████████████▉            │ 5.49 ms
004@1.0.0 │██████████████████████████▊             │ 5.27 ms
…         │                                        │ 77.43 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2160 | 7.88 | 9.74 | 540.58 |
| 020@1.0.0 | 2160 | 7.56 | 9.43 | 402.03 |
| 021@1.0.0 | 2160 | 6.61 | 9.02 | 417.82 |
| 063@1.0.0 | 2160 | 6.48 | 8.51 | 484.83 |
| 048@1.0.0 | 2160 | 6.44 | 9.27 | 411.01 |
| 074@1.0.0 | 2160 | 6.38 | 8.39 | 331.64 |
| 006@1.0.0 | 2160 | 6.21 | 8.98 | 410.62 |
| 075@1.0.0 | 2160 | 6.17 | 8.13 | 427.41 |
| 026@1.0.0 | 2160 | 6.10 | 8.49 | 420.57 |
| 001@1.0.0 | 2160 | 6.04 | 8.04 | 396.82 |
| 018@1.0.0 | 2160 | 5.96 | 8.92 | 460.83 |
| 024@1.0.0 | 2160 | 5.63 | 8.45 | 475.93 |
| 011@1.0.0 | 2160 | 5.52 | 7.50 | 428.09 |
| 054@1.0.0 | 2160 | 5.49 | 8.53 | 386.84 |
| 004@1.0.0 | 2160 | 5.27 | 8.20 | 299.75 |
| 003@1.0.0 | 2160 | 5.25 | 8.07 | 307.17 |
| 045@1.0.0 | 2160 | 5.23 | 6.50 | 420.78 |
| 010@1.0.0 | 2160 | 5.21 | 6.95 | 384.87 |
| 090@1.0.0 | 2160 | 4.88 | 7.06 | 359.50 |
| 030@1.0.0 | 2160 | 4.87 | 6.27 | 355.11 |
| 025@1.0.0 | 2160 | 4.84 | 6.96 | 374.23 |
| 027@1.0.0 | 2160 | 4.66 | 7.01 | 464.88 |
| 076@1.0.0 | 2160 | 4.52 | 6.18 | 382.24 |
| 044@1.0.0 | 2160 | 4.50 | 6.24 | 453.84 |
| 002@1.0.0 | 2160 | 4.31 | 5.91 | 366.75 |
| 016@1.0.0 | 2160 | 4.28 | 6.77 | 363.08 |
| 008@1.0.0 | 2160 | 4.04 | 6.36 | 333.17 |
| 017@1.0.0 | 2160 | 3.91 | 6.24 | 306.56 |
| 083@1.0.0 | 2160 | 3.90 | 5.90 | 460.61 |
| 028@1.0.0 | 2160 | 3.88 | 5.78 | 373.26 |
| 078@1.0.0 | 2160 | 3.67 | 5.93 | 316.06 |
| 084@1.0.0 | 2160 | 3.41 | 5.75 | 276.56 |
| EFRuP@1.0.0 | 2160 | 1.90 | 4.61 | 26.90 |
| 091@1.0.0 | 2160 | 0.17 | 0.28 | 2.88 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 4.3 | 0.5 | 1.6 | 3.2 | 3.9 |
| 48/s | 8.9 | 0.5 | 1.7 | 4.0 | 9.7 |

```
TMS dataprep   │████████████████████████████████████▊   │ 8.90 ms
event-director │██                                      │ 0.50 ms
typology-proc  │████████████████▌                       │ 4.00 ms
TADProc        │████████████████████████████████████████│ 9.70 ms
```

Stages sum to **23.1 ms** against a **40.6 ms** mean round trip — **43 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-31-lowrate-probe`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 24/s | 33.4 ms | 29.4 ms | -12 % ✅ |
| 48/s | 50.5 ms | 40.6 ms | -20 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-33-tp-fanin-scard/repeat/metrics.json`. Raw evidence in `evidence/`.*
