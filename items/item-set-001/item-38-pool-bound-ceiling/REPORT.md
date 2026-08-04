# item-38-pool-bound-ceiling — pool bound: push to 84/96/108

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **96 txn/s** (+36 vs item-34-ceiling-with-tp) |
| Lossless throughput | 108 txn/s |
| Overall completion | 100.0 % (12960/12960) |
| pacs002 rows before run | 357,169 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 84/s | 83.79 | 3780 | 3780 | 100.0 % | **52.9** | 39.2 | 100.7 | 373.1 | ✅ pass |
| 96/s | 95.85 | 4320 | 4320 | 100.0 % | **114.3** | 59.6 | 480.1 | 940.6 | ✅ pass |
| 108/s | 107.82 | 4860 | 4860 | 100.0 % | **5430.9** | 5006.6 | 10132.6 | 10645.1 | ❌ fail |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["84", "96", "108"]
    y-axis "mean round trip (ms)" 0 --> 5974
    line [52.9, 114.3, 5430.9]
    bar [200, 200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **96 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **70.8 % busy** (29.2 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 27.27 ms
ed-1       │███████████▎                            │ 7.67 ms
nats-1     │█████████▏                              │ 6.20 ms
tms-1      │████████▋                               │ 5.85 ms
valkey-1   │████▌                                   │ 3.05 ms
tadp-1     │████▎                                   │ 2.91 ms
rule-054-1 │██▊                                     │ 1.86 ms
rule-063-1 │██▊                                     │ 1.85 ms
rule-011-1 │██▊                                     │ 1.84 ms
rule-010-1 │██▋                                     │ 1.83 ms
rule-048-1 │██▋                                     │ 1.83 ms
rule-020-1 │██▋                                     │ 1.81 ms
rule-075-1 │██▋                                     │ 1.80 ms
rule-007-1 │██▍                                     │ 1.61 ms
…          │                                        │ 34.30 ms in 28 more
```

Total across all containers: **101.7 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **35.4 % busy** (64.6 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 59.10 ms
```

Total across all containers: **59.1 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 4320 transactions. Sum of means: **383.3 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
021@1.0.0 │████████████████████████████████████████│ 30.23 ms
020@1.0.0 │████████████████████████████████▋       │ 24.64 ms
074@1.0.0 │███████████████████████████████▏        │ 23.53 ms
018@1.0.0 │████████████████████████████▏           │ 21.24 ms
006@1.0.0 │██████████████████████████▊             │ 20.20 ms
063@1.0.0 │██████████████████████████▎             │ 19.80 ms
054@1.0.0 │████████████████████████▏               │ 18.27 ms
048@1.0.0 │██████████████████████▎                 │ 16.82 ms
075@1.0.0 │█████████████████████▋                  │ 16.34 ms
007@1.0.0 │█████████████████████▏                  │ 15.96 ms
004@1.0.0 │████████████████▏                       │ 12.22 ms
003@1.0.0 │███████████████▊                        │ 11.93 ms
024@1.0.0 │███████████████▏                        │ 11.43 ms
001@1.0.0 │███████████████▏                        │ 11.42 ms
011@1.0.0 │████████████▉                           │ 9.77 ms
…         │                                        │ 119.54 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 021@1.0.0 | 4320 | 30.23 | 210.15 | 495.07 |
| 020@1.0.0 | 4320 | 24.64 | 146.13 | 402.12 |
| 074@1.0.0 | 4320 | 23.53 | 117.88 | 435.92 |
| 018@1.0.0 | 4320 | 21.24 | 71.97 | 438.13 |
| 006@1.0.0 | 4320 | 20.20 | 53.65 | 448.81 |
| 063@1.0.0 | 4320 | 19.80 | 85.44 | 358.17 |
| 054@1.0.0 | 4320 | 18.27 | 54.45 | 360.70 |
| 048@1.0.0 | 4320 | 16.82 | 55.21 | 399.29 |
| 075@1.0.0 | 4320 | 16.34 | 52.98 | 271.53 |
| 007@1.0.0 | 4320 | 15.96 | 22.13 | 631.76 |
| 004@1.0.0 | 4320 | 12.22 | 21.12 | 335.64 |
| 003@1.0.0 | 4320 | 11.93 | 21.91 | 330.79 |
| 024@1.0.0 | 4320 | 11.43 | 20.71 | 338.17 |
| 001@1.0.0 | 4320 | 11.42 | 20.45 | 371.78 |
| 011@1.0.0 | 4320 | 9.77 | 16.09 | 321.73 |
| 026@1.0.0 | 4320 | 9.56 | 19.92 | 354.76 |
| 090@1.0.0 | 4320 | 8.62 | 13.66 | 355.42 |
| 025@1.0.0 | 4320 | 7.89 | 13.14 | 386.99 |
| 016@1.0.0 | 4320 | 7.77 | 14.62 | 375.89 |
| 008@1.0.0 | 4320 | 7.76 | 14.26 | 379.40 |
| 010@1.0.0 | 4320 | 7.35 | 14.55 | 234.01 |
| 027@1.0.0 | 4320 | 7.16 | 12.88 | 383.12 |
| 030@1.0.0 | 4320 | 7.09 | 13.08 | 334.11 |
| 017@1.0.0 | 4320 | 6.75 | 13.84 | 331.40 |
| 045@1.0.0 | 4320 | 6.69 | 13.12 | 355.44 |
| 076@1.0.0 | 4320 | 6.68 | 13.64 | 209.15 |
| 044@1.0.0 | 4320 | 6.62 | 13.13 | 364.15 |
| 084@1.0.0 | 4320 | 6.37 | 10.59 | 387.23 |
| 028@1.0.0 | 4320 | 5.40 | 11.01 | 295.43 |
| 078@1.0.0 | 4320 | 5.33 | 10.95 | 277.05 |
| 002@1.0.0 | 4320 | 5.15 | 10.76 | 340.07 |
| 083@1.0.0 | 4320 | 4.99 | 10.44 | 341.10 |
| EFRuP@1.0.0 | 4320 | 2.22 | 6.43 | 23.68 |
| 091@1.0.0 | 4320 | 0.14 | 0.26 | 3.56 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 84/s | 10.6 | 0.5 | 1.4 | 6.7 | 11.2 |
| 96/s | 20.6 | 0.5 | 1.6 | 17.1 | 15.2 |
| 108/s | 38.0 | 0.5 | 1.2 | 5.1 | 19.1 |

```
TMS dataprep   │████████████████████████████████████████│ 20.60 ms
event-director │█                                       │ 0.50 ms
typology-proc  │█████████████████████████████████▎      │ 17.10 ms
TADProc        │█████████████████████████████▌          │ 15.20 ms
```

Stages sum to **53.4 ms** against a **114.3 ms** mean round trip — **53 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-34-ceiling-with-tp`

No overlapping rate stages, so no like-for-like latency comparison is possible.

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-38-pool-bound-ceiling/metrics.json`. Raw evidence in `evidence/`.*
