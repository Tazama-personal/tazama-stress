# discard — cold-start discard run

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **0 txn/s** |
| Lossless throughput | 84 txn/s |
| Overall completion | 100.0 % (3780/3780) |
| pacs002 rows before run | 429,289 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 84/s | 83.85 | 3780 | 3780 | 100.0 % | **333.0** | 90.8 | 2042.7 | 3083.3 | ❌ fail |

## Per-service breakdown

Measured at **84 txn/s** (no rate passed; lowest rate shown).

### CPU on core (10.10.80.32)

Host was **76.6 % busy** (23.4 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 27.92 ms
ed-1       │███████████▏                            │ 7.73 ms
tms-1      │██████████▋                             │ 7.39 ms
nats-1     │████████▌                               │ 5.92 ms
valkey-1   │████▋                                   │ 3.26 ms
tadp-1     │████▍                                   │ 3.04 ms
rule-075-1 │███▋                                    │ 2.55 ms
rule-007-1 │███▋                                    │ 2.51 ms
rule-020-1 │███▌                                    │ 2.47 ms
rule-010-1 │███▌                                    │ 2.42 ms
rule-011-1 │███▌                                    │ 2.40 ms
rule-054-1 │███▍                                    │ 2.39 ms
rule-048-1 │███▍                                    │ 2.39 ms
rule-063-1 │███▍                                    │ 2.35 ms
…          │                                        │ 55.48 ms in 28 more
```

Total across all containers: **130.2 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **15.5 % busy** (84.5 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 26.36 ms
```

Total across all containers: **26.4 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 3780 transactions. Sum of means: **167.4 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 10.60 ms
020@1.0.0 │██████████████████████▉                 │ 6.08 ms
021@1.0.0 │██████████████████████▉                 │ 6.05 ms
048@1.0.0 │█████████████████████▉                  │ 5.81 ms
075@1.0.0 │█████████████████████▍                  │ 5.68 ms
074@1.0.0 │█████████████████████▏                  │ 5.61 ms
063@1.0.0 │█████████████████████                   │ 5.57 ms
018@1.0.0 │████████████████████▊                   │ 5.51 ms
054@1.0.0 │████████████████████▊                   │ 5.50 ms
011@1.0.0 │████████████████████▍                   │ 5.39 ms
006@1.0.0 │███████████████████▉                    │ 5.28 ms
010@1.0.0 │███████████████████▊                    │ 5.25 ms
008@1.0.0 │███████████████████▌                    │ 5.18 ms
003@1.0.0 │███████████████████▍                    │ 5.14 ms
001@1.0.0 │██████████████████▊                     │ 4.97 ms
…         │                                        │ 79.77 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 3780 | 10.60 | 21.87 | 606.32 |
| 020@1.0.0 | 3780 | 6.08 | 13.18 | 357.31 |
| 021@1.0.0 | 3780 | 6.05 | 14.06 | 326.90 |
| 048@1.0.0 | 3780 | 5.81 | 13.47 | 327.26 |
| 075@1.0.0 | 3780 | 5.68 | 13.19 | 251.07 |
| 074@1.0.0 | 3780 | 5.61 | 12.29 | 356.91 |
| 063@1.0.0 | 3780 | 5.57 | 12.71 | 335.91 |
| 018@1.0.0 | 3780 | 5.51 | 13.08 | 272.19 |
| 054@1.0.0 | 3780 | 5.50 | 12.86 | 357.80 |
| 011@1.0.0 | 3780 | 5.39 | 12.85 | 321.18 |
| 006@1.0.0 | 3780 | 5.28 | 12.75 | 271.94 |
| 010@1.0.0 | 3780 | 5.25 | 12.93 | 349.69 |
| 008@1.0.0 | 3780 | 5.18 | 13.34 | 295.35 |
| 003@1.0.0 | 3780 | 5.14 | 12.64 | 339.35 |
| 001@1.0.0 | 3780 | 4.97 | 11.60 | 273.11 |
| 026@1.0.0 | 3780 | 4.82 | 11.93 | 282.96 |
| 004@1.0.0 | 3780 | 4.75 | 10.98 | 266.90 |
| 024@1.0.0 | 3780 | 4.70 | 9.86 | 340.58 |
| 045@1.0.0 | 3780 | 4.54 | 10.68 | 307.16 |
| 002@1.0.0 | 3780 | 4.50 | 11.65 | 312.35 |
| 044@1.0.0 | 3780 | 4.50 | 11.35 | 285.99 |
| 017@1.0.0 | 3780 | 4.48 | 11.98 | 345.84 |
| 030@1.0.0 | 3780 | 4.47 | 11.07 | 263.63 |
| 090@1.0.0 | 3780 | 4.45 | 12.17 | 292.36 |
| 016@1.0.0 | 3780 | 4.42 | 10.84 | 324.68 |
| 076@1.0.0 | 3780 | 4.35 | 10.52 | 349.78 |
| 025@1.0.0 | 3780 | 4.34 | 10.68 | 300.93 |
| EFRuP@1.0.0 | 3780 | 4.34 | 14.00 | 62.59 |
| 027@1.0.0 | 3780 | 4.33 | 10.54 | 320.22 |
| 028@1.0.0 | 3780 | 4.20 | 11.26 | 299.20 |
| 083@1.0.0 | 3780 | 4.14 | 8.97 | 337.52 |
| 078@1.0.0 | 3780 | 4.14 | 11.22 | 292.89 |
| 084@1.0.0 | 3780 | 4.08 | 10.42 | 322.24 |
| 091@1.0.0 | 3780 | 0.20 | 0.36 | 25.94 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 84/s | 26.5 | 0.5 | 2.9 | 81.7 | 35.4 |

```
TMS dataprep   │█████████████                           │ 26.50 ms
event-director │▎                                       │ 0.50 ms
typology-proc  │████████████████████████████████████████│ 81.70 ms
TADProc        │█████████████████▍                      │ 35.40 ms
```

Stages sum to **144.1 ms** against a **333.0 ms** mean round trip — **57 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-42-prep-fair/discard/metrics.json`. Raw evidence in `evidence/`.*
