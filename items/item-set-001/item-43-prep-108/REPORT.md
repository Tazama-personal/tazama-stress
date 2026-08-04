# item-43-prep-108 — prepared stmts: can 108 pass?

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **108 txn/s** (+12 vs item-42-prep-fair) |
| Lossless throughput | 108 txn/s |
| Overall completion | 100.0 % (9180/9180) |
| pacs002 rows before run | 441,409 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 96/s | 95.90 | 4320 | 4320 | 100.0 % | **211.0** | 46.4 | 2160.4 | 2960.6 | ❌ fail |
| 108/s | 107.82 | 4860 | 4860 | 100.0 % | **156.6** | 85.8 | 559.3 | 1516.9 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["96", "108"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [211.0, 156.6]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **108 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **76.1 % busy** (23.9 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 24.83 ms
ed-1       │███████████▌                            │ 7.11 ms
tms-1      │█████████▋                              │ 5.95 ms
nats-1     │████████▊                               │ 5.46 ms
tadp-1     │████▍                                   │ 2.72 ms
valkey-1   │████▍                                   │ 2.71 ms
rule-048-1 │███                                     │ 1.90 ms
rule-075-1 │███                                     │ 1.90 ms
rule-011-1 │███                                     │ 1.89 ms
rule-010-1 │███                                     │ 1.89 ms
rule-020-1 │███                                     │ 1.86 ms
rule-063-1 │██▉                                     │ 1.80 ms
rule-054-1 │██▉                                     │ 1.79 ms
rule-021-1 │██▋                                     │ 1.64 ms
…          │                                        │ 34.01 ms in 28 more
```

Total across all containers: **97.5 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **34.7 % busy** (65.3 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 50.00 ms
```

Total across all containers: **50.0 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 4860 transactions. Sum of means: **310.1 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
006@1.0.0 │████████████████████████████████████████│ 19.96 ms
021@1.0.0 │██████████████████████████████████████▏ │ 19.02 ms
074@1.0.0 │███████████████████████████████████     │ 17.47 ms
020@1.0.0 │██████████████████████████████████▍     │ 17.12 ms
054@1.0.0 │█████████████████████████████████▎      │ 16.61 ms
063@1.0.0 │████████████████████████████████▍       │ 16.13 ms
007@1.0.0 │████████████████████████████████        │ 15.98 ms
075@1.0.0 │████████████████████████████▏           │ 14.03 ms
048@1.0.0 │███████████████████████████▋            │ 13.77 ms
018@1.0.0 │█████████████████████████▌              │ 12.74 ms
004@1.0.0 │███████████████████████                 │ 11.46 ms
024@1.0.0 │█████████████████▊                      │ 8.85 ms
008@1.0.0 │█████████████████▍                      │ 8.65 ms
011@1.0.0 │████████████████▍                       │ 8.16 ms
001@1.0.0 │████████████████▎                       │ 8.14 ms
…         │                                        │ 101.99 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 006@1.0.0 | 4860 | 19.96 | 29.55 | 627.23 |
| 021@1.0.0 | 4860 | 19.02 | 30.52 | 556.42 |
| 074@1.0.0 | 4860 | 17.47 | 30.61 | 465.78 |
| 020@1.0.0 | 4860 | 17.12 | 29.95 | 453.92 |
| 054@1.0.0 | 4860 | 16.61 | 25.70 | 497.80 |
| 063@1.0.0 | 4860 | 16.13 | 23.90 | 516.80 |
| 007@1.0.0 | 4860 | 15.98 | 19.14 | 725.08 |
| 075@1.0.0 | 4860 | 14.03 | 25.18 | 357.91 |
| 048@1.0.0 | 4860 | 13.77 | 26.08 | 487.20 |
| 018@1.0.0 | 4860 | 12.74 | 25.29 | 396.79 |
| 004@1.0.0 | 4860 | 11.46 | 14.07 | 470.33 |
| 024@1.0.0 | 4860 | 8.85 | 13.03 | 467.61 |
| 008@1.0.0 | 4860 | 8.65 | 14.76 | 287.74 |
| 011@1.0.0 | 4860 | 8.16 | 14.75 | 350.14 |
| 001@1.0.0 | 4860 | 8.14 | 14.21 | 340.80 |
| 026@1.0.0 | 4860 | 8.03 | 13.39 | 344.76 |
| 030@1.0.0 | 4860 | 7.89 | 12.65 | 328.57 |
| 010@1.0.0 | 4860 | 7.85 | 14.37 | 382.77 |
| 076@1.0.0 | 4860 | 7.04 | 12.91 | 317.55 |
| 016@1.0.0 | 4860 | 6.93 | 13.43 | 265.90 |
| 017@1.0.0 | 4860 | 6.21 | 12.41 | 259.14 |
| 045@1.0.0 | 4860 | 5.96 | 11.77 | 352.16 |
| 003@1.0.0 | 4860 | 5.88 | 12.89 | 197.16 |
| 044@1.0.0 | 4860 | 5.71 | 11.62 | 366.95 |
| 090@1.0.0 | 4860 | 5.02 | 9.38 | 448.98 |
| 025@1.0.0 | 4860 | 4.80 | 9.94 | 253.78 |
| 027@1.0.0 | 4860 | 4.74 | 9.82 | 271.39 |
| 028@1.0.0 | 4860 | 4.72 | 9.99 | 313.98 |
| 078@1.0.0 | 4860 | 4.64 | 9.84 | 381.12 |
| 002@1.0.0 | 4860 | 4.57 | 9.40 | 284.91 |
| 083@1.0.0 | 4860 | 4.43 | 9.72 | 369.38 |
| 084@1.0.0 | 4860 | 4.41 | 9.97 | 171.32 |
| EFRuP@1.0.0 | 4860 | 3.03 | 8.80 | 34.28 |
| 091@1.0.0 | 4860 | 0.15 | 0.28 | 3.03 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 96/s | 12.5 | 0.4 | 1.8 | 1109.8 | 15.5 |
| 108/s | 19.7 | 0.5 | 2.6 | 35.5 | 21.9 |

```
TMS dataprep   │██████████████████████▎                 │ 19.70 ms
event-director │▋                                       │ 0.50 ms
typology-proc  │████████████████████████████████████████│ 35.50 ms
TADProc        │████████████████████████▋               │ 21.90 ms
```

Stages sum to **77.6 ms** against a **156.6 ms** mean round trip — **50 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-42-prep-fair`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 96/s | 159.4 ms | 211.0 ms | +32 % ❌ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-43-prep-108/metrics.json`. Raw evidence in `evidence/`.*
