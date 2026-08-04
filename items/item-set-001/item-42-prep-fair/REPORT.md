# item-42-prep-fair — prepared stmts, fair-volume A/B vs item-41

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **96 txn/s** (+0 vs item-41-revert-verify) |
| Lossless throughput | 96 txn/s |
| Overall completion | 100.0 % (8100/8100) |
| pacs002 rows before run | 433,189 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 84/s | 83.84 | 3780 | 3780 | 100.0 % | **96.9** | 46.4 | 311.3 | 1123.8 | ✅ pass |
| 96/s | 95.85 | 4320 | 4320 | 100.0 % | **159.4** | 70.5 | 779.9 | 1534.9 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["84", "96"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [96.9, 159.4]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **96 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **74.3 % busy** (25.7 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 25.85 ms
ed-1       │███████████▊                            │ 7.63 ms
tms-1      │██████████▌                             │ 6.80 ms
nats-1     │████████▉                               │ 5.75 ms
valkey-1   │████▌                                   │ 2.92 ms
tadp-1     │████▍                                   │ 2.83 ms
rule-075-1 │███▎                                    │ 2.09 ms
rule-011-1 │███▎                                    │ 2.07 ms
rule-010-1 │███▏                                    │ 2.04 ms
rule-020-1 │███▏                                    │ 2.04 ms
rule-054-1 │███▏                                    │ 1.99 ms
rule-048-1 │███▏                                    │ 1.99 ms
rule-063-1 │███                                     │ 1.93 ms
rule-021-1 │██▊                                     │ 1.80 ms
…          │                                        │ 39.05 ms in 28 more
```

Total across all containers: **106.8 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **29.5 % busy** (70.5 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 46.69 ms
```

Total across all containers: **46.7 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 4320 transactions. Sum of means: **348.2 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
021@1.0.0 │████████████████████████████████████████│ 18.94 ms
020@1.0.0 │██████████████████████████████████████  │ 17.97 ms
063@1.0.0 │█████████████████████████████████████▉  │ 17.95 ms
007@1.0.0 │███████████████████████████████████▉    │ 16.97 ms
048@1.0.0 │██████████████████████████████████▌     │ 16.35 ms
054@1.0.0 │████████████████████████████████▎       │ 15.30 ms
075@1.0.0 │████████████████████████████████▎       │ 15.28 ms
018@1.0.0 │███████████████████████████████▉        │ 15.11 ms
074@1.0.0 │███████████████████████████████▏        │ 14.73 ms
006@1.0.0 │█████████████████████████▍              │ 12.00 ms
030@1.0.0 │████████████████████████▌               │ 11.59 ms
011@1.0.0 │███████████████████████▉                │ 11.30 ms
004@1.0.0 │███████████████████████▎                │ 11.04 ms
001@1.0.0 │███████████████████████▏                │ 10.96 ms
010@1.0.0 │██████████████████████▎                 │ 10.53 ms
…         │                                        │ 132.12 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 021@1.0.0 | 4320 | 18.94 | 26.28 | 824.40 |
| 020@1.0.0 | 4320 | 17.97 | 25.77 | 847.24 |
| 063@1.0.0 | 4320 | 17.95 | 23.91 | 778.40 |
| 007@1.0.0 | 4320 | 16.97 | 20.36 | 892.22 |
| 048@1.0.0 | 4320 | 16.35 | 26.00 | 547.88 |
| 054@1.0.0 | 4320 | 15.30 | 21.20 | 734.54 |
| 075@1.0.0 | 4320 | 15.28 | 25.62 | 569.47 |
| 018@1.0.0 | 4320 | 15.11 | 21.23 | 702.73 |
| 074@1.0.0 | 4320 | 14.73 | 21.02 | 679.65 |
| 006@1.0.0 | 4320 | 12.00 | 21.60 | 500.98 |
| 030@1.0.0 | 4320 | 11.59 | 12.10 | 774.33 |
| 011@1.0.0 | 4320 | 11.30 | 14.71 | 649.83 |
| 004@1.0.0 | 4320 | 11.04 | 13.01 | 748.71 |
| 001@1.0.0 | 4320 | 10.96 | 13.22 | 744.94 |
| 010@1.0.0 | 4320 | 10.53 | 13.89 | 652.04 |
| 026@1.0.0 | 4320 | 10.48 | 13.59 | 710.49 |
| 024@1.0.0 | 4320 | 10.45 | 13.42 | 698.86 |
| 008@1.0.0 | 4320 | 9.98 | 13.46 | 628.82 |
| 003@1.0.0 | 4320 | 9.95 | 13.26 | 646.46 |
| 078@1.0.0 | 4320 | 8.76 | 10.52 | 671.96 |
| 090@1.0.0 | 4320 | 8.19 | 10.68 | 658.03 |
| 076@1.0.0 | 4320 | 8.02 | 12.21 | 558.33 |
| 045@1.0.0 | 4320 | 7.36 | 11.34 | 554.09 |
| 002@1.0.0 | 4320 | 7.22 | 10.43 | 620.45 |
| 044@1.0.0 | 4320 | 7.10 | 11.44 | 527.83 |
| 083@1.0.0 | 4320 | 7.10 | 9.80 | 610.84 |
| 017@1.0.0 | 4320 | 7.09 | 12.02 | 466.63 |
| 028@1.0.0 | 4320 | 5.55 | 10.68 | 498.96 |
| 016@1.0.0 | 4320 | 5.49 | 11.28 | 303.63 |
| 027@1.0.0 | 4320 | 5.41 | 11.27 | 431.05 |
| 084@1.0.0 | 4320 | 5.36 | 9.53 | 431.91 |
| 025@1.0.0 | 4320 | 5.14 | 10.72 | 536.42 |
| EFRuP@1.0.0 | 4320 | 3.04 | 9.11 | 53.54 |
| 091@1.0.0 | 4320 | 0.44 | 0.30 | 220.73 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 84/s | 13.8 | 0.5 | 1.7 | 22.3 | 18.6 |
| 96/s | 25.0 | 0.5 | 2.1 | 78.2 | 26.6 |

```
TMS dataprep   │████████████▊                           │ 25.00 ms
event-director │▎                                       │ 0.50 ms
typology-proc  │████████████████████████████████████████│ 78.20 ms
TADProc        │█████████████▋                          │ 26.60 ms
```

Stages sum to **130.3 ms** against a **159.4 ms** mean round trip — **18 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-41-revert-verify`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 84/s | 446.0 ms | 96.9 ms | -78 % ✅ |
| 96/s | 158.0 ms | 159.4 ms | +1 % · |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-42-prep-fair/metrics.json`. Raw evidence in `evidence/`.*
