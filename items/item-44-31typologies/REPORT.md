# item-44-31typologies — 31 typologies, stock TP, pool bound + prepared stmts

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
| **Qualified throughput** | **0 txn/s** (-108 vs item-43-prep-108) |
| Lossless throughput | 24 txn/s |
| Overall completion | 32.1 % (2080/6480) |
| pacs002 rows before run | 450,839 |
| Valkey fan-in leaks | 8593 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 23.95 | 1080 | 1080 | 100.0 % | **202.9** | 105.7 | 791.3 | 1180.7 | ❌ fail |
| 48/s | 47.89 | 2160 | 683 | 31.6 % | **10166.9** | 10643.4 | 16288.4 | 16901.8 | ❌ fail |
| 72/s | 71.88 | 3240 | 317 | 9.8 % | **10478.5** | 12836.3 | 13688.9 | 13815.8 | ❌ fail |

## Per-service breakdown

Measured at **24 txn/s** (no rate passed; lowest rate shown).

### CPU on core (10.10.80.32)

Host was **59.6 % busy** (40.4 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 140.74 ms
tadp-1     │███████████████                         │ 52.88 ms
ed-1       │████████▋                               │ 30.32 ms
nats-1     │████▏                                   │ 14.44 ms
valkey-1   │███                                     │ 10.47 ms
tms-1      │██▏                                     │ 7.26 ms
rule-007-1 │█                                       │ 3.60 ms
rule-011-1 │█                                       │ 3.46 ms
rule-020-1 │█                                       │ 3.43 ms
rule-048-1 │█                                       │ 3.40 ms
rule-010-1 │█                                       │ 3.37 ms
rule-063-1 │▉                                       │ 3.25 ms
rule-021-1 │▉                                       │ 3.23 ms
rule-083-1 │▉                                       │ 3.23 ms
…          │                                        │ 79.44 ms in 28 more
```

Total across all containers: **362.5 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **4.5 % busy** (95.5 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 24.11 ms
```

Total across all containers: **24.1 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 1080 transactions. Sum of means: **96.7 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.78 ms
021@1.0.0 │████████████████████████████▋           │ 3.41 ms
020@1.0.0 │██████████████████████████▋             │ 3.18 ms
006@1.0.0 │██████████████████████████              │ 3.10 ms
054@1.0.0 │██████████████████████████              │ 3.10 ms
011@1.0.0 │█████████████████████████▉              │ 3.09 ms
074@1.0.0 │█████████████████████████▊              │ 3.07 ms
008@1.0.0 │█████████████████████████▍              │ 3.03 ms
048@1.0.0 │█████████████████████████▎              │ 3.02 ms
002@1.0.0 │█████████████████████████▎              │ 3.02 ms
063@1.0.0 │█████████████████████████▏              │ 3.00 ms
003@1.0.0 │█████████████████████████               │ 2.98 ms
028@1.0.0 │█████████████████████████               │ 2.98 ms
026@1.0.0 │████████████████████████▊               │ 2.95 ms
025@1.0.0 │████████████████████████▍               │ 2.92 ms
…         │                                        │ 49.12 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 1080 | 4.78 | 9.50 | 218.31 |
| 021@1.0.0 | 1080 | 3.41 | 7.80 | 148.44 |
| 020@1.0.0 | 1080 | 3.18 | 7.81 | 69.04 |
| 006@1.0.0 | 1080 | 3.10 | 7.22 | 108.58 |
| 054@1.0.0 | 1080 | 3.10 | 6.72 | 134.01 |
| 011@1.0.0 | 1080 | 3.09 | 6.50 | 151.56 |
| 074@1.0.0 | 1080 | 3.07 | 6.59 | 108.11 |
| 008@1.0.0 | 1080 | 3.03 | 6.25 | 72.38 |
| 048@1.0.0 | 1080 | 3.02 | 6.61 | 111.50 |
| 002@1.0.0 | 1080 | 3.02 | 6.24 | 194.37 |
| 063@1.0.0 | 1080 | 3.00 | 6.58 | 96.22 |
| 003@1.0.0 | 1080 | 2.98 | 6.58 | 114.65 |
| 028@1.0.0 | 1080 | 2.98 | 6.36 | 134.37 |
| 026@1.0.0 | 1080 | 2.95 | 6.60 | 143.87 |
| 025@1.0.0 | 1080 | 2.92 | 6.07 | 181.13 |
| 075@1.0.0 | 1080 | 2.92 | 6.33 | 135.27 |
| 027@1.0.0 | 1080 | 2.88 | 6.06 | 142.65 |
| 018@1.0.0 | 1080 | 2.87 | 6.50 | 123.92 |
| 083@1.0.0 | 1080 | 2.87 | 6.41 | 135.12 |
| 016@1.0.0 | 1080 | 2.83 | 6.60 | 112.83 |
| 004@1.0.0 | 1080 | 2.82 | 6.44 | 102.83 |
| 078@1.0.0 | 1080 | 2.82 | 7.23 | 77.55 |
| 017@1.0.0 | 1080 | 2.81 | 5.60 | 163.84 |
| 024@1.0.0 | 1080 | 2.76 | 6.00 | 154.59 |
| 076@1.0.0 | 1080 | 2.73 | 6.20 | 107.45 |
| 010@1.0.0 | 1080 | 2.72 | 5.80 | 120.18 |
| 090@1.0.0 | 1080 | 2.71 | 5.85 | 103.59 |
| 001@1.0.0 | 1080 | 2.70 | 5.56 | 66.01 |
| 044@1.0.0 | 1080 | 2.68 | 5.83 | 106.39 |
| 084@1.0.0 | 1080 | 2.65 | 6.19 | 117.24 |
| 045@1.0.0 | 1080 | 2.56 | 4.94 | 125.53 |
| 030@1.0.0 | 1080 | 2.56 | 5.80 | 62.03 |
| EFRuP@1.0.0 | 1080 | 2.10 | 6.08 | 12.52 |
| 091@1.0.0 | 1080 | 0.15 | 0.22 | 1.03 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 8.0 | 2.7 | 1.0 | 28.0 | 21.6 |
| 48/s | 18.7 | 3.5 | 31.9 | 111.7 | 2072.7 |
| 72/s | 31.2 | 12.7 | 34.9 | 1571.5 | 509.0 |

```
TMS dataprep   │███████████▍                            │ 8.00 ms
event-director │███▉                                    │ 2.70 ms
typology-proc  │████████████████████████████████████████│ 28.00 ms
TADProc        │██████████████████████████████▉         │ 21.60 ms
```

Stages sum to **60.3 ms** against a **202.9 ms** mean round trip — **70 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

> ⚠ Above ~70 % unattributed with nothing saturated, the cost is usually in-process work no stage timer covers. That signature is how the APM agent was found.

## Against `item-43-prep-108`

No overlapping rate stages, so no like-for-like latency comparison is possible.

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-44-31typologies/metrics.json`. Raw evidence in `evidence/`.*
