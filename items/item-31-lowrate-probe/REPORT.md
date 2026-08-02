# item-31-lowrate-probe — low-rate probe after volume restore

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **48 txn/s** (-36 vs run1) |
| Lossless throughput | 48 txn/s |
| Overall completion | 100.0 % (3240/3240) |
| pacs002 rows before run | 297,839 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 87 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 23.96 | 1080 | 1080 | 100.0 % | **33.4** | 30.8 | 44.8 | 70.1 | ✅ pass |
| 48/s | 47.90 | 2160 | 2160 | 100.0 % | **50.5** | 36.7 | 86.8 | 419.8 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["24", "48"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [33.4, 50.5]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **48 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **50.8 % busy** (49.2 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 45.55 ms
ed-1       │███████▉                                │ 8.99 ms
tms-1      │███████▋                                │ 8.73 ms
nats-1     │███████▌                                │ 8.57 ms
valkey-1   │████▉                                   │ 5.51 ms
tadp-1     │███▎                                    │ 3.67 ms
rule-011-1 │██▏                                     │ 2.43 ms
rule-054-1 │██▏                                     │ 2.39 ms
rule-020-1 │██▏                                     │ 2.38 ms
rule-063-1 │██                                      │ 2.31 ms
rule-021-1 │██                                      │ 2.30 ms
rule-007-1 │██                                      │ 2.28 ms
rule-010-1 │█▉                                      │ 2.16 ms
rule-006-1 │█▉                                      │ 2.14 ms
…          │                                        │ 47.62 ms in 28 more
```

Total across all containers: **147.0 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **13.8 % busy** (86.2 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 44.48 ms
```

Total across all containers: **44.5 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2160 transactions. Sum of means: **161.5 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 8.84 ms
020@1.0.0 │███████████████████████████████▊        │ 7.01 ms
018@1.0.0 │████████████████████████████▎           │ 6.25 ms
063@1.0.0 │████████████████████████████▎           │ 6.24 ms
054@1.0.0 │████████████████████████████▏           │ 6.20 ms
024@1.0.0 │███████████████████████████▎            │ 6.01 ms
074@1.0.0 │███████████████████████████             │ 5.96 ms
021@1.0.0 │██████████████████████████▏             │ 5.78 ms
006@1.0.0 │█████████████████████████▊              │ 5.69 ms
048@1.0.0 │████████████████████████▉               │ 5.51 ms
010@1.0.0 │████████████████████████▊               │ 5.47 ms
026@1.0.0 │████████████████████████▍               │ 5.38 ms
011@1.0.0 │███████████████████████▋                │ 5.21 ms
016@1.0.0 │███████████████████████▌                │ 5.19 ms
001@1.0.0 │██████████████████████▉                 │ 5.05 ms
…         │                                        │ 71.66 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2160 | 8.84 | 9.15 | 610.36 |
| 020@1.0.0 | 2160 | 7.01 | 8.40 | 526.35 |
| 018@1.0.0 | 2160 | 6.25 | 7.66 | 427.74 |
| 063@1.0.0 | 2160 | 6.24 | 7.63 | 472.12 |
| 054@1.0.0 | 2160 | 6.20 | 7.94 | 437.87 |
| 024@1.0.0 | 2160 | 6.01 | 7.76 | 401.23 |
| 074@1.0.0 | 2160 | 5.96 | 7.58 | 459.28 |
| 021@1.0.0 | 2160 | 5.78 | 8.01 | 436.90 |
| 006@1.0.0 | 2160 | 5.69 | 7.81 | 318.24 |
| 048@1.0.0 | 2160 | 5.51 | 7.89 | 335.47 |
| 010@1.0.0 | 2160 | 5.47 | 6.66 | 498.26 |
| 026@1.0.0 | 2160 | 5.38 | 7.73 | 401.99 |
| 011@1.0.0 | 2160 | 5.21 | 6.66 | 460.10 |
| 016@1.0.0 | 2160 | 5.19 | 6.28 | 469.62 |
| 001@1.0.0 | 2160 | 5.05 | 7.17 | 472.77 |
| 027@1.0.0 | 2160 | 4.94 | 6.44 | 490.38 |
| 075@1.0.0 | 2160 | 4.76 | 7.40 | 233.47 |
| 090@1.0.0 | 2160 | 4.73 | 6.43 | 388.63 |
| 004@1.0.0 | 2160 | 4.71 | 7.41 | 261.23 |
| 008@1.0.0 | 2160 | 4.68 | 6.19 | 479.52 |
| 044@1.0.0 | 2160 | 4.66 | 5.68 | 488.24 |
| 030@1.0.0 | 2160 | 4.66 | 5.77 | 455.13 |
| 003@1.0.0 | 2160 | 4.49 | 7.15 | 131.11 |
| 076@1.0.0 | 2160 | 4.27 | 5.75 | 385.76 |
| 025@1.0.0 | 2160 | 3.97 | 6.13 | 468.77 |
| 017@1.0.0 | 2160 | 3.85 | 5.83 | 268.38 |
| 045@1.0.0 | 2160 | 3.85 | 6.02 | 411.46 |
| 028@1.0.0 | 2160 | 3.30 | 5.51 | 267.51 |
| 002@1.0.0 | 2160 | 3.24 | 5.33 | 190.32 |
| 078@1.0.0 | 2160 | 3.22 | 5.20 | 265.02 |
| 083@1.0.0 | 2160 | 3.21 | 5.21 | 294.47 |
| 084@1.0.0 | 2160 | 2.95 | 5.42 | 117.91 |
| EFRuP@1.0.0 | 2160 | 2.02 | 5.06 | 21.18 |
| 091@1.0.0 | 2160 | 0.16 | 0.28 | 1.11 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 3.7 | 0.5 | 1.5 | 3.1 | 4.4 |
| 48/s | 7.1 | 0.5 | 1.7 | 5.2 | 9.8 |

```
TMS dataprep   │█████████████████████████████           │ 7.10 ms
event-director │██                                      │ 0.50 ms
typology-proc  │█████████████████████▎                  │ 5.20 ms
TADProc        │████████████████████████████████████████│ 9.80 ms
```

Stages sum to **22.6 ms** against a **50.5 ms** mean round trip — **55 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `run1`

No overlapping rate stages, so no like-for-like latency comparison is possible.

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-31-lowrate-probe/metrics.json`. Raw evidence in `evidence/`.*
