# item-48-max-sla — max-latency SLA: find qualifying TPS

### Latency vs arrival rate

![Latency vs arrival rate](charts/latency.png)

### CPU per service, per transaction

![CPU per service, per transaction](charts/services.png)

### Per-rule processing time

![Per-rule processing time](charts/rules.png)

### Pipeline stages (p95)

![Pipeline stages (p95)](charts/stages.png)

## Per-service milliseconds @ 6 txn/s

Round trip mean **67.9 ms**, completion **100.0 %**, compared against `item-47-breaking-point` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 10 % | █░░░░░░░░░ of 8 cores | 2.5 | | 149.99 |
| 33 rules (busiest: rule-007) | 2 % | ░░░░░░░░░░ of 33 cores | — | | 91.63 |
| TADProc | 8 % | █░░░░░░░░░ of 4 cores | 5.7 | | 58.52 |
| event-director | 4 % | ░░░░░░░░░░ of 4 cores | 2.7 | | 30.94 |
| Valkey | 16 % | ██░░░░░░░░ of 1 core | — | | 28.70 |
| PostgreSQL | — |   | — | | 24.41 |
| NATS | 10 % | █░░░░░░░░░ of 1 core | — | | 17.83 |
| TMS | 3 % | ░░░░░░░░░░ of 2 cores | 4.0 | | 12.34 |
| event-flow | 2 % | ░░░░░░░░░░ of 1 core | — | | 2.74 |
| postgres | — |   | — | | 2.69 |
| hasura | — |   | — | | 2.45 |
| pgadmin | — |   | — | | 0.09 |

Core host **17.7 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 10 % | 20 % | 29 % | 36 % |
| typology-proc | 8 cores | 10 % | 19 % | 26 % | 32 % |
| TADProc | 4 cores | 8 % | 15 % | 23 % | 30 % |
| Valkey **(single-threaded)** | 1 core | 16 % | 20 % | 23 % | 26 % |
| event-director | 4 cores | 4 % | 8 % | 11 % | 15 % |
| TMS | 2 cores | 3 % | 5 % | 8 % | 10 % |
| busiest rule | 1 core | 2 % | 4 % | 5 % | 7 % |
| event-flow | 1 core | 2 % | 3 % | 4 % | 6 % |
| *core host overall* | 16 cores | 17.7 % | 32.1 % | 44.4 % | 55.6 % |

| | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|
| round trip mean | 68 ms | 68 ms | 70 ms | 100 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % |
| SLA | ❌ | ❌ | ❌ | ❌ |

**No rate met the SLA.**

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **0 txn/s** (-24 vs item-47-breaking-point) |
| Lossless throughput | 24 txn/s |
| Overall completion | 100.0 % (2700/2700) |
| pacs002 rows before run | 477,299 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 6/s | 6.01 | 270 | 270 | 100.0 % | **67.9** | 63.7 | 99.6 | 140.2 | ❌ fail |
| 12/s | 11.97 | 540 | 540 | 100.0 % | **68.2** | 62.1 | 91.2 | 274.2 | ❌ fail |
| 18/s | 17.98 | 810 | 810 | 100.0 % | **69.8** | 61.6 | 116.7 | 207.7 | ❌ fail |
| 24/s | 23.96 | 1080 | 1080 | 100.0 % | **100.4** | 80.9 | 234.0 | 358.7 | ❌ fail |

## Per-service breakdown

Measured at **24 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **55.6 % busy** (44.4 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 115.26 ms
tadp-1     │██████████████████▉                     │ 54.42 ms
ed-1       │█████████▌                              │ 27.35 ms
nats-1     │█████▋                                  │ 16.13 ms
valkey-1   │████▏                                   │ 11.74 ms
tms-1      │███▏                                    │ 9.10 ms
rule-020-1 │█▏                                      │ 3.23 ms
rule-007-1 │█▏                                      │ 3.12 ms
rule-075-1 │█                                       │ 3.06 ms
rule-011-1 │█                                       │ 3.06 ms
rule-010-1 │█                                       │ 3.03 ms
rule-048-1 │█                                       │ 2.98 ms
rule-003-1 │█                                       │ 2.93 ms
rule-018-1 │█                                       │ 2.91 ms
…          │                                        │ 72.62 ms in 28 more
```

Total across all containers: **331.0 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **5.4 % busy** (94.6 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 30.82 ms
```

Total across all containers: **30.8 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 1080 transactions. Sum of means: **104.3 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 5.06 ms
021@1.0.0 │███████████████████████████████▏        │ 3.94 ms
006@1.0.0 │███████████████████████████████▏        │ 3.94 ms
020@1.0.0 │██████████████████████████████▏         │ 3.81 ms
075@1.0.0 │█████████████████████████████▌          │ 3.74 ms
074@1.0.0 │█████████████████████████████▎          │ 3.71 ms
048@1.0.0 │████████████████████████████▉           │ 3.65 ms
054@1.0.0 │████████████████████████████▊           │ 3.64 ms
063@1.0.0 │████████████████████████████▍           │ 3.60 ms
008@1.0.0 │███████████████████████████▌            │ 3.48 ms
011@1.0.0 │█████████████████████████▉              │ 3.28 ms
018@1.0.0 │█████████████████████████▏              │ 3.19 ms
003@1.0.0 │█████████████████████████               │ 3.16 ms
010@1.0.0 │████████████████████████▉               │ 3.15 ms
001@1.0.0 │████████████████████████▊               │ 3.14 ms
…         │                                        │ 49.84 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 1080 | 5.06 | 9.59 | 254.60 |
| 021@1.0.0 | 1080 | 3.94 | 6.64 | 153.23 |
| 006@1.0.0 | 1080 | 3.94 | 6.79 | 161.93 |
| 020@1.0.0 | 1080 | 3.81 | 7.32 | 69.37 |
| 075@1.0.0 | 1080 | 3.74 | 5.76 | 160.78 |
| 074@1.0.0 | 1080 | 3.71 | 6.76 | 148.12 |
| 048@1.0.0 | 1080 | 3.65 | 6.64 | 179.28 |
| 054@1.0.0 | 1080 | 3.64 | 6.14 | 189.26 |
| 063@1.0.0 | 1080 | 3.60 | 6.21 | 126.73 |
| 008@1.0.0 | 1080 | 3.48 | 6.38 | 189.27 |
| 011@1.0.0 | 1080 | 3.28 | 6.12 | 129.22 |
| 018@1.0.0 | 1080 | 3.19 | 6.15 | 108.24 |
| 003@1.0.0 | 1080 | 3.16 | 6.03 | 123.92 |
| 010@1.0.0 | 1080 | 3.15 | 6.40 | 131.75 |
| 001@1.0.0 | 1080 | 3.14 | 5.73 | 174.75 |
| 078@1.0.0 | 1080 | 3.06 | 6.00 | 178.53 |
| 028@1.0.0 | 1080 | 3.06 | 5.78 | 166.47 |
| 016@1.0.0 | 1080 | 3.06 | 5.48 | 227.36 |
| 030@1.0.0 | 1080 | 3.05 | 5.78 | 149.19 |
| 024@1.0.0 | 1080 | 3.02 | 5.42 | 169.37 |
| 017@1.0.0 | 1080 | 2.97 | 5.20 | 172.76 |
| 026@1.0.0 | 1080 | 2.93 | 5.87 | 105.61 |
| 004@1.0.0 | 1080 | 2.89 | 5.83 | 138.07 |
| 045@1.0.0 | 1080 | 2.89 | 5.40 | 149.99 |
| 076@1.0.0 | 1080 | 2.85 | 5.62 | 150.61 |
| 084@1.0.0 | 1080 | 2.79 | 5.85 | 163.29 |
| 044@1.0.0 | 1080 | 2.79 | 5.49 | 170.78 |
| 090@1.0.0 | 1080 | 2.55 | 5.60 | 104.54 |
| 027@1.0.0 | 1080 | 2.54 | 5.64 | 125.53 |
| 083@1.0.0 | 1080 | 2.52 | 5.58 | 199.00 |
| 025@1.0.0 | 1080 | 2.44 | 5.05 | 102.62 |
| 002@1.0.0 | 1080 | 2.29 | 5.07 | 88.11 |
| EFRuP@1.0.0 | 1080 | 1.99 | 5.49 | 18.27 |
| 091@1.0.0 | 1080 | 0.15 | 0.23 | 2.22 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 6/s | 4.0 | 2.7 | 0.7 | 2.5 | 5.7 |
| 12/s | 4.4 | 2.2 | 0.7 | 2.8 | 6.0 |
| 18/s | 4.4 | 2.3 | 0.7 | 3.1 | 10.0 |
| 24/s | 7.5 | 2.7 | 0.8 | 7.2 | 18.1 |

```
TMS dataprep   │████████████████▋                       │ 7.50 ms
event-director │██████                                  │ 2.70 ms
typology-proc  │███████████████▉                        │ 7.20 ms
TADProc        │████████████████████████████████████████│ 18.10 ms
```

Stages sum to **35.5 ms** against a **100.4 ms** mean round trip — **65 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-47-breaking-point`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 24/s | 105.1 ms | 100.4 ms | -4 % · |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-48-max-sla/metrics.json`. Raw evidence in `evidence/`.*
