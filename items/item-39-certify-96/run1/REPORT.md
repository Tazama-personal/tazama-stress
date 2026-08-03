# run1 — cert run 1: pool bound + TP perf

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **96 txn/s** (+36 vs item-34-ceiling-with-tp) |
| Lossless throughput | 96 txn/s |
| Overall completion | 100.0 % (8100/8100) |
| pacs002 rows before run | 370,249 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

> ⚠ **Dataset differs by 18 %** from the comparison item
> (314,839 → 370,249 pacs002 rows).
> Rule cost is history-sensitive; treat the delta as indicative, not attributed.

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 84/s | 83.77 | 3780 | 3780 | 100.0 % | **84.8** | 46.1 | 241.3 | 884.6 | ✅ pass |
| 96/s | 95.82 | 4320 | 4320 | 100.0 % | **110.8** | 61.9 | 457.5 | 692.3 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["84", "96"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [84.8, 110.8]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **96 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **71.8 % busy** (28.2 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 27.16 ms
ed-1       │███████████                             │ 7.51 ms
tms-1      │██████████▎                             │ 6.94 ms
nats-1     │█████████                               │ 6.09 ms
valkey-1   │████▎                                   │ 2.92 ms
tadp-1     │████▏                                   │ 2.83 ms
rule-011-1 │██▊                                     │ 1.86 ms
rule-048-1 │██▊                                     │ 1.85 ms
rule-075-1 │██▊                                     │ 1.84 ms
rule-010-1 │██▊                                     │ 1.84 ms
rule-020-1 │██▊                                     │ 1.84 ms
rule-054-1 │██▋                                     │ 1.78 ms
rule-063-1 │██▋                                     │ 1.75 ms
rule-021-1 │██▍                                     │ 1.61 ms
…          │                                        │ 34.51 ms in 28 more
```

Total across all containers: **102.3 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **35.4 % busy** (64.6 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 58.49 ms
```

Total across all containers: **58.5 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 4320 transactions. Sum of means: **323 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
021@1.0.0 │████████████████████████████████████████│ 21.52 ms
020@1.0.0 │███████████████████████████████████████▍│ 21.17 ms
018@1.0.0 │████████████████████████████████████▏   │ 19.47 ms
054@1.0.0 │██████████████████████████████▉         │ 16.59 ms
048@1.0.0 │█████████████████████████████▍          │ 15.84 ms
006@1.0.0 │█████████████████████████████▍          │ 15.81 ms
063@1.0.0 │████████████████████████████▍           │ 15.29 ms
075@1.0.0 │███████████████████████████▍            │ 14.74 ms
074@1.0.0 │██████████████████████████▎             │ 14.12 ms
007@1.0.0 │██████████████████████▏                 │ 11.90 ms
003@1.0.0 │███████████████████▋                    │ 10.58 ms
024@1.0.0 │███████████████████▍                    │ 10.46 ms
004@1.0.0 │███████████████████▍                    │ 10.43 ms
001@1.0.0 │██████████████████▋                     │ 10.02 ms
026@1.0.0 │████████████████▋                       │ 8.91 ms
…         │                                        │ 106.12 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 021@1.0.0 | 4320 | 21.52 | 64.97 | 469.79 |
| 020@1.0.0 | 4320 | 21.17 | 41.89 | 498.59 |
| 018@1.0.0 | 4320 | 19.47 | 36.09 | 524.02 |
| 054@1.0.0 | 4320 | 16.59 | 30.82 | 429.70 |
| 048@1.0.0 | 4320 | 15.84 | 33.06 | 411.73 |
| 006@1.0.0 | 4320 | 15.81 | 39.06 | 540.91 |
| 063@1.0.0 | 4320 | 15.29 | 31.65 | 330.42 |
| 075@1.0.0 | 4320 | 14.74 | 32.28 | 348.39 |
| 074@1.0.0 | 4320 | 14.12 | 36.24 | 339.78 |
| 007@1.0.0 | 4320 | 11.90 | 19.62 | 530.52 |
| 003@1.0.0 | 4320 | 10.58 | 21.86 | 301.67 |
| 024@1.0.0 | 4320 | 10.46 | 21.48 | 335.00 |
| 004@1.0.0 | 4320 | 10.43 | 19.46 | 389.77 |
| 001@1.0.0 | 4320 | 10.02 | 20.27 | 351.88 |
| 026@1.0.0 | 4320 | 8.91 | 18.43 | 340.35 |
| 011@1.0.0 | 4320 | 8.21 | 15.10 | 309.30 |
| 010@1.0.0 | 4320 | 7.90 | 15.45 | 306.43 |
| 017@1.0.0 | 4320 | 7.16 | 13.75 | 279.43 |
| 030@1.0.0 | 4320 | 6.90 | 12.78 | 318.98 |
| 090@1.0.0 | 4320 | 6.75 | 14.26 | 305.18 |
| 027@1.0.0 | 4320 | 6.71 | 13.48 | 350.52 |
| 008@1.0.0 | 4320 | 6.53 | 13.28 | 274.06 |
| 016@1.0.0 | 4320 | 6.32 | 13.40 | 235.68 |
| 076@1.0.0 | 4320 | 6.21 | 13.04 | 273.64 |
| 044@1.0.0 | 4320 | 5.90 | 12.40 | 203.46 |
| 045@1.0.0 | 4320 | 5.72 | 12.05 | 234.73 |
| 025@1.0.0 | 4320 | 5.71 | 12.12 | 220.53 |
| 002@1.0.0 | 4320 | 4.91 | 10.19 | 278.10 |
| 084@1.0.0 | 4320 | 4.78 | 9.91 | 373.50 |
| 028@1.0.0 | 4320 | 4.68 | 9.64 | 280.77 |
| 083@1.0.0 | 4320 | 4.61 | 9.95 | 247.19 |
| 078@1.0.0 | 4320 | 4.60 | 10.45 | 198.84 |
| EFRuP@1.0.0 | 4320 | 2.38 | 6.96 | 34.80 |
| 091@1.0.0 | 4320 | 0.14 | 0.28 | 1.21 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 84/s | 13.3 | 0.5 | 1.7 | 26.2 | 16.5 |
| 96/s | 20.6 | 0.4 | 1.6 | 20.7 | 17.2 |

```
TMS dataprep   │███████████████████████████████████████▊│ 20.60 ms
event-director │▊                                       │ 0.40 ms
typology-proc  │████████████████████████████████████████│ 20.70 ms
TADProc        │█████████████████████████████████▎      │ 17.20 ms
```

Stages sum to **58.9 ms** against a **110.8 ms** mean round trip — **47 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-34-ceiling-with-tp`

No overlapping rate stages, so no like-for-like latency comparison is possible.

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-39-certify-96/run1/metrics.json`. Raw evidence in `evidence/`.*
