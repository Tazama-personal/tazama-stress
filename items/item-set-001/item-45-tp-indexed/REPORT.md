# item-45-tp-indexed — TP network-map index, 31 typologies

### Latency vs arrival rate

![Latency vs arrival rate](charts/latency.png)

### CPU per service, per transaction

![CPU per service, per transaction](charts/services.png)

### Per-rule processing time

![Per-rule processing time](charts/rules.png)

### Pipeline stages (p95)

![Pipeline stages (p95)](charts/stages.png)

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **24 txn/s** |
| Lossless throughput | 24 txn/s |
| Overall completion | 51.8 % (3358/6480) |
| pacs002 rows before run | 457,479 |
| Valkey fan-in leaks | 5967 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 23.95 | 1080 | 1080 | 100.0 % | **158.8** | 75.6 | 765.6 | 1172.0 | ✅ pass |
| 48/s | 47.91 | 2160 | 1377 | 63.8 % | **14922.3** | 15007.8 | 29269.1 | 30424.4 | ❌ fail |
| 72/s | 71.89 | 3240 | 901 | 27.8 % | **10717.6** | 11170.0 | 14245.9 | 18556.0 | ❌ fail |

## Per-service breakdown

Measured at **24 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **54.4 % busy** (45.6 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 124.12 ms
tadp-1     │████████████████▉                       │ 52.46 ms
ed-1       │█████████▎                              │ 28.83 ms
nats-1     │████▉                                   │ 15.09 ms
valkey-1   │███▎                                    │ 10.17 ms
tms-1      │██▎                                     │ 6.94 ms
rule-007-1 │█                                       │ 2.92 ms
rule-006-1 │▉                                       │ 2.79 ms
rule-074-1 │▉                                       │ 2.71 ms
rule-011-1 │▉                                       │ 2.70 ms
rule-020-1 │▉                                       │ 2.69 ms
rule-048-1 │▉                                       │ 2.69 ms
rule-075-1 │▉                                       │ 2.66 ms
rule-010-1 │▉                                       │ 2.66 ms
…          │                                        │ 66.93 ms in 28 more
```

Total across all containers: **326.4 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **4.3 % busy** (95.7 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 22.65 ms
```

Total across all containers: **22.6 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 1080 transactions. Sum of means: **83.3 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.39 ms
006@1.0.0 │██████████████████████████▋             │ 2.93 ms
008@1.0.0 │██████████████████████████▍             │ 2.90 ms
074@1.0.0 │█████████████████████████▌              │ 2.80 ms
020@1.0.0 │█████████████████████████▍              │ 2.79 ms
048@1.0.0 │█████████████████████████▍              │ 2.79 ms
021@1.0.0 │████████████████████████▉               │ 2.73 ms
003@1.0.0 │████████████████████████▏               │ 2.65 ms
054@1.0.0 │████████████████████████                │ 2.64 ms
011@1.0.0 │███████████████████████▉                │ 2.62 ms
075@1.0.0 │███████████████████████▊                │ 2.61 ms
018@1.0.0 │███████████████████████▎                │ 2.56 ms
063@1.0.0 │███████████████████████▎                │ 2.55 ms
010@1.0.0 │███████████████████████                 │ 2.53 ms
030@1.0.0 │███████████████████████                 │ 2.53 ms
…         │                                        │ 41.31 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 1080 | 4.39 | 7.95 | 208.50 |
| 006@1.0.0 | 1080 | 2.93 | 6.20 | 130.44 |
| 008@1.0.0 | 1080 | 2.90 | 5.80 | 74.63 |
| 074@1.0.0 | 1080 | 2.80 | 5.54 | 72.42 |
| 020@1.0.0 | 1080 | 2.79 | 5.67 | 97.36 |
| 048@1.0.0 | 1080 | 2.79 | 5.50 | 145.38 |
| 021@1.0.0 | 1080 | 2.73 | 6.41 | 88.15 |
| 003@1.0.0 | 1080 | 2.65 | 6.02 | 99.03 |
| 054@1.0.0 | 1080 | 2.64 | 5.71 | 67.91 |
| 011@1.0.0 | 1080 | 2.62 | 6.23 | 89.95 |
| 075@1.0.0 | 1080 | 2.61 | 5.58 | 88.96 |
| 018@1.0.0 | 1080 | 2.56 | 5.63 | 100.75 |
| 063@1.0.0 | 1080 | 2.55 | 5.33 | 62.08 |
| 010@1.0.0 | 1080 | 2.53 | 5.47 | 106.36 |
| 030@1.0.0 | 1080 | 2.53 | 5.70 | 66.97 |
| 026@1.0.0 | 1080 | 2.52 | 5.72 | 73.81 |
| 001@1.0.0 | 1080 | 2.45 | 5.13 | 85.42 |
| 004@1.0.0 | 1080 | 2.43 | 5.12 | 80.08 |
| 090@1.0.0 | 1080 | 2.43 | 5.60 | 117.82 |
| 044@1.0.0 | 1080 | 2.42 | 5.07 | 93.43 |
| 076@1.0.0 | 1080 | 2.39 | 5.04 | 130.96 |
| 078@1.0.0 | 1080 | 2.36 | 5.52 | 67.00 |
| 084@1.0.0 | 1080 | 2.34 | 5.38 | 76.03 |
| 027@1.0.0 | 1080 | 2.32 | 5.11 | 86.16 |
| 028@1.0.0 | 1080 | 2.29 | 5.10 | 56.55 |
| 083@1.0.0 | 1080 | 2.25 | 5.17 | 90.03 |
| 016@1.0.0 | 1080 | 2.25 | 4.74 | 97.84 |
| 024@1.0.0 | 1080 | 2.23 | 4.75 | 93.59 |
| 025@1.0.0 | 1080 | 2.21 | 5.01 | 86.43 |
| 045@1.0.0 | 1080 | 2.20 | 4.98 | 63.27 |
| 017@1.0.0 | 1080 | 2.19 | 5.29 | 72.92 |
| 002@1.0.0 | 1080 | 2.00 | 4.51 | 59.70 |
| EFRuP@1.0.0 | 1080 | 1.88 | 5.35 | 18.25 |
| 091@1.0.0 | 1080 | 0.14 | 0.19 | 1.65 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 6.3 | 2.3 | 0.8 | 14.4 | 31.6 |
| 48/s | 15.4 | 2.8 | 10.8 | 1249.7 | 45.2 |
| 72/s | 18.7 | 3.0 | 15.0 | 97.9 | 512.9 |

```
TMS dataprep   │████████                                │ 6.30 ms
event-director │██▉                                     │ 2.30 ms
typology-proc  │██████████████████▎                     │ 14.40 ms
TADProc        │████████████████████████████████████████│ 31.60 ms
```

Stages sum to **54.6 ms** against a **158.8 ms** mean round trip — **66 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-44-31typologies`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 24/s | 202.9 ms | 158.8 ms | -22 % ✅ |
| 48/s | 10166.9 ms | 14922.3 ms | +47 % ❌ |
| 72/s | 10478.5 ms | 10717.6 ms | +2 % · |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-45-tp-indexed/metrics.json`. Raw evidence in `evidence/`.*
