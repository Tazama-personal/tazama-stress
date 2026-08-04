# warm — prepared statements, warm re-run

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **96 txn/s** (+0 vs item-38-pool-bound-ceiling) |
| Lossless throughput | 108 txn/s |
| Overall completion | 100.0 % (12960/12960) |
| pacs002 rows before run | 407,989 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 84/s | 83.81 | 3780 | 3780 | 100.0 % | **121.4** | 65.9 | 389.0 | 1255.7 | ✅ pass |
| 96/s | 95.85 | 4320 | 4320 | 100.0 % | **145.5** | 82.7 | 484.6 | 1075.5 | ✅ pass |
| 108/s | 107.78 | 4860 | 4860 | 100.0 % | **802.3** | 560.5 | 2236.9 | 2572.1 | ❌ fail |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["84", "96", "108"]
    y-axis "mean round trip (ms)" 0 --> 883
    line [121.4, 145.5, 802.3]
    bar [200, 200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **96 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **73.8 % busy** (26.2 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 26.83 ms
ed-1       │███████████▊                            │ 7.85 ms
tms-1      │█████████▌                              │ 6.40 ms
nats-1     │████████▋                               │ 5.77 ms
valkey-1   │████▌                                   │ 3.04 ms
tadp-1     │████▍                                   │ 2.94 ms
rule-011-1 │███                                     │ 2.01 ms
rule-010-1 │███                                     │ 2.01 ms
rule-075-1 │███                                     │ 1.99 ms
rule-020-1 │██▉                                     │ 1.95 ms
rule-048-1 │██▉                                     │ 1.94 ms
rule-007-1 │██▉                                     │ 1.93 ms
rule-054-1 │██▉                                     │ 1.92 ms
rule-063-1 │██▉                                     │ 1.91 ms
…          │                                        │ 38.09 ms in 28 more
```

Total across all containers: **106.6 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **27.2 % busy** (72.8 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 43.23 ms
```

Total across all containers: **43.2 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 4320 transactions. Sum of means: **261.7 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
063@1.0.0 │████████████████████████████████████████│ 19.87 ms
007@1.0.0 │█████████████████████████████▌          │ 14.65 ms
021@1.0.0 │███████████████████████████▎            │ 13.53 ms
020@1.0.0 │█████████████████████████▍              │ 12.63 ms
018@1.0.0 │████████████████████████▉               │ 12.38 ms
011@1.0.0 │██████████████████████▏                 │ 11.01 ms
074@1.0.0 │████████████████████▉                   │ 10.34 ms
008@1.0.0 │███████████████████▉                    │ 9.89 ms
001@1.0.0 │███████████████████▏                    │ 9.53 ms
003@1.0.0 │██████████████████▌                     │ 9.19 ms
026@1.0.0 │████████████████▊                       │ 8.35 ms
048@1.0.0 │████████████████▌                       │ 8.20 ms
054@1.0.0 │████████████████▎                       │ 8.09 ms
075@1.0.0 │███████████████▊                        │ 7.82 ms
010@1.0.0 │███████████████                         │ 7.43 ms
…         │                                        │ 98.83 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 063@1.0.0 | 4320 | 19.87 | 17.64 | 867.53 |
| 007@1.0.0 | 4320 | 14.65 | 17.63 | 817.20 |
| 021@1.0.0 | 4320 | 13.53 | 17.92 | 654.05 |
| 020@1.0.0 | 4320 | 12.63 | 17.56 | 669.38 |
| 018@1.0.0 | 4320 | 12.38 | 16.17 | 676.36 |
| 011@1.0.0 | 4320 | 11.01 | 13.31 | 633.18 |
| 074@1.0.0 | 4320 | 10.34 | 15.66 | 616.65 |
| 008@1.0.0 | 4320 | 9.89 | 12.88 | 622.24 |
| 001@1.0.0 | 4320 | 9.53 | 11.85 | 720.94 |
| 003@1.0.0 | 4320 | 9.19 | 11.61 | 652.99 |
| 026@1.0.0 | 4320 | 8.35 | 10.91 | 524.14 |
| 048@1.0.0 | 4320 | 8.20 | 15.30 | 354.85 |
| 054@1.0.0 | 4320 | 8.09 | 14.80 | 346.26 |
| 075@1.0.0 | 4320 | 7.82 | 15.52 | 315.03 |
| 010@1.0.0 | 4320 | 7.43 | 11.73 | 687.84 |
| 004@1.0.0 | 4320 | 7.39 | 12.05 | 536.19 |
| 006@1.0.0 | 4320 | 7.12 | 14.21 | 289.54 |
| 083@1.0.0 | 4320 | 6.88 | 8.34 | 594.20 |
| 017@1.0.0 | 4320 | 6.77 | 10.46 | 503.88 |
| 045@1.0.0 | 4320 | 6.62 | 11.22 | 554.81 |
| 025@1.0.0 | 4320 | 6.29 | 9.29 | 561.57 |
| 076@1.0.0 | 4320 | 6.25 | 9.88 | 457.07 |
| 030@1.0.0 | 4320 | 5.75 | 10.04 | 537.36 |
| 078@1.0.0 | 4320 | 5.53 | 8.67 | 505.75 |
| 027@1.0.0 | 4320 | 5.47 | 8.79 | 482.17 |
| 024@1.0.0 | 4320 | 5.20 | 10.46 | 344.10 |
| 084@1.0.0 | 4320 | 4.98 | 8.29 | 400.81 |
| 016@1.0.0 | 4320 | 4.74 | 9.88 | 277.81 |
| 044@1.0.0 | 4320 | 4.63 | 9.55 | 267.77 |
| 090@1.0.0 | 4320 | 3.93 | 8.57 | 321.64 |
| 028@1.0.0 | 4320 | 3.88 | 8.09 | 253.08 |
| 002@1.0.0 | 4320 | 3.70 | 8.24 | 199.20 |
| EFRuP@1.0.0 | 4320 | 3.18 | 9.31 | 52.21 |
| 091@1.0.0 | 4320 | 0.52 | 0.30 | 270.13 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 84/s | 17.2 | 0.5 | 2.0 | 25.6 | 21.2 |
| 96/s | 17.4 | 0.5 | 2.7 | 40.3 | 23.1 |
| 108/s | 35.3 | 0.5 | 4.5 | 90.3 | 33.5 |

```
TMS dataprep   │█████████████████▎                      │ 17.40 ms
event-director │▌                                       │ 0.50 ms
typology-proc  │████████████████████████████████████████│ 40.30 ms
TADProc        │██████████████████████▉                 │ 23.10 ms
```

Stages sum to **81.3 ms** against a **145.5 ms** mean round trip — **44 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-38-pool-bound-ceiling`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 84/s | 52.9 ms | 121.4 ms | +129 % ❌ |
| 96/s | 114.3 ms | 145.5 ms | +27 % ❌ |
| 108/s | 5430.9 ms | 802.3 ms | -85 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-40-prepared-stmts/warm/metrics.json`. Raw evidence in `evidence/`.*
