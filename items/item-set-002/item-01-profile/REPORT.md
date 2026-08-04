# item-01-profile — baseline with CPU+memory+IO profiling

### Latency vs arrival rate

![Latency vs arrival rate](charts/latency.png)

### CPU per service, per transaction

![CPU per service, per transaction](charts/services.png)

### Memory per service (current vs peak)

![Memory per service (current vs peak)](charts/memory.png)

### Block IO per transaction

![Block IO per transaction](charts/io.png)

### Per-rule processing time

![Per-rule processing time](charts/rules.png)

### Pipeline stages (p95)

![Pipeline stages (p95)](charts/stages.png)

## Per-service milliseconds @ 6 txn/s

Round trip mean **65.5 ms**, completion **100.0 %**.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 9 % | █░░░░░░░░░ of 8 cores | 2.2 | | 132.73 |
| 33 rules (busiest: rule-007) | 2 % | ░░░░░░░░░░ of 33 cores | — | | 94.98 |
| TADProc | 8 % | █░░░░░░░░░ of 4 cores | 5.8 | | 58.81 |
| event-director | 4 % | ░░░░░░░░░░ of 4 cores | 2.1 | | 30.75 |
| Valkey | 16 % | ██░░░░░░░░ of 1 core | — | | 28.66 |
| PostgreSQL | — |   | — | | 24.36 |
| NATS | 10 % | █░░░░░░░░░ of 1 core | — | | 18.94 |
| TMS | 3 % | ░░░░░░░░░░ of 2 cores | 3.7 | | 10.33 |
| hasura | — |   | — | | 2.97 |
| postgres | — |   | — | | 2.81 |
| event-flow | 2 % | ░░░░░░░░░░ of 1 core | — | | 2.78 |
| pgadmin | — |   | — | | 0.11 |

Core host **17.1 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 10 % | 20 % | 29 % | 34 % |
| typology-proc | 8 cores | 9 % | 18 % | 25 % | 31 % |
| TADProc | 4 cores | 8 % | 15 % | 22 % | 29 % |
| Valkey **(single-threaded)** | 1 core | 16 % | 19 % | 23 % | 25 % |
| event-director | 4 cores | 4 % | 8 % | 11 % | 14 % |
| TMS | 2 cores | 3 % | 6 % | 7 % | 8 % |
| busiest rule | 1 core | 2 % | 4 % | 5 % | 7 % |
| event-flow | 1 core | 2 % | 3 % | 4 % | 6 % |
| *core host overall* | 16 cores | 17.1 % | 31.6 % | 42.7 % | 53.2 % |

| | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|
| round trip mean | 66 ms | 68 ms | 69 ms | 102 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % |
| SLA | ❌ | ❌ | ❌ | ❌ |

**No rate met the SLA.**

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **0 txn/s** |
| Lossless throughput | 24 txn/s |
| Overall completion | 100.0 % (2700/2700) |
| pacs002 rows before run | 480,619 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 6/s | 6.01 | 270 | 270 | 100.0 % | **65.5** | 61.6 | 91.5 | 121.7 | ❌ fail |
| 12/s | 11.97 | 540 | 540 | 100.0 % | **68.0** | 62.3 | 97.8 | 195.9 | ❌ fail |
| 18/s | 17.97 | 810 | 810 | 100.0 % | **69.0** | 61.6 | 120.0 | 179.4 | ❌ fail |
| 24/s | 23.97 | 1080 | 1080 | 100.0 % | **102.4** | 78.2 | 279.1 | 434.8 | ❌ fail |

## Per-service breakdown

Measured at **24 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **53.2 % busy** (46.8 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 113.43 ms
tadp-1     │██████████████████▍                     │ 52.22 ms
ed-1       │█████████▎                              │ 26.30 ms
nats-1     │█████▌                                  │ 15.46 ms
valkey-1   │████                                    │ 11.52 ms
tms-1      │██▊                                     │ 7.69 ms
rule-007-1 │█▏                                      │ 3.20 ms
rule-048-1 │█▏                                      │ 3.09 ms
rule-011-1 │█▏                                      │ 3.02 ms
rule-010-1 │█                                       │ 2.97 ms
rule-020-1 │█                                       │ 2.92 ms
rule-075-1 │█                                       │ 2.89 ms
rule-001-1 │█                                       │ 2.87 ms
rule-021-1 │█                                       │ 2.81 ms
…          │                                        │ 70.08 ms in 28 more
```

Total across all containers: **320.5 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **5.5 % busy** (94.5 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 31.25 ms
```

Total across all containers: **31.3 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 1080 transactions. Sum of means: **103.7 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 5.19 ms
020@1.0.0 │█████████████████████████████▉          │ 3.88 ms
021@1.0.0 │█████████████████████████████▌          │ 3.83 ms
006@1.0.0 │█████████████████████████████▍          │ 3.82 ms
054@1.0.0 │█████████████████████████████▍          │ 3.81 ms
074@1.0.0 │█████████████████████████████▏          │ 3.78 ms
048@1.0.0 │█████████████████████████████▏          │ 3.78 ms
075@1.0.0 │█████████████████████████████           │ 3.76 ms
018@1.0.0 │███████████████████████████▏            │ 3.52 ms
063@1.0.0 │██████████████████████████▋             │ 3.45 ms
008@1.0.0 │█████████████████████████▊              │ 3.35 ms
011@1.0.0 │████████████████████████▊               │ 3.21 ms
004@1.0.0 │████████████████████████▍               │ 3.17 ms
010@1.0.0 │████████████████████████▎               │ 3.15 ms
001@1.0.0 │████████████████████████▏               │ 3.14 ms
…         │                                        │ 48.87 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 1080 | 5.19 | 9.01 | 255.16 |
| 020@1.0.0 | 1080 | 3.88 | 7.09 | 200.41 |
| 021@1.0.0 | 1080 | 3.83 | 6.68 | 140.46 |
| 006@1.0.0 | 1080 | 3.82 | 6.84 | 157.91 |
| 054@1.0.0 | 1080 | 3.81 | 6.82 | 143.81 |
| 074@1.0.0 | 1080 | 3.78 | 6.21 | 128.46 |
| 048@1.0.0 | 1080 | 3.78 | 7.54 | 121.06 |
| 075@1.0.0 | 1080 | 3.76 | 6.46 | 170.17 |
| 018@1.0.0 | 1080 | 3.52 | 6.43 | 137.95 |
| 063@1.0.0 | 1080 | 3.45 | 6.45 | 145.99 |
| 008@1.0.0 | 1080 | 3.35 | 6.32 | 150.59 |
| 011@1.0.0 | 1080 | 3.21 | 6.21 | 149.67 |
| 004@1.0.0 | 1080 | 3.17 | 5.73 | 179.94 |
| 010@1.0.0 | 1080 | 3.15 | 6.10 | 165.49 |
| 001@1.0.0 | 1080 | 3.14 | 5.98 | 180.46 |
| 003@1.0.0 | 1080 | 3.14 | 5.42 | 154.98 |
| 028@1.0.0 | 1080 | 3.08 | 6.08 | 178.91 |
| 024@1.0.0 | 1080 | 2.94 | 5.18 | 178.95 |
| 076@1.0.0 | 1080 | 2.92 | 5.90 | 166.23 |
| 045@1.0.0 | 1080 | 2.92 | 6.07 | 139.98 |
| 044@1.0.0 | 1080 | 2.91 | 5.76 | 144.95 |
| 030@1.0.0 | 1080 | 2.83 | 5.35 | 120.39 |
| 026@1.0.0 | 1080 | 2.75 | 5.13 | 139.08 |
| 078@1.0.0 | 1080 | 2.73 | 5.62 | 168.82 |
| 090@1.0.0 | 1080 | 2.72 | 5.83 | 129.81 |
| 017@1.0.0 | 1080 | 2.71 | 6.24 | 189.07 |
| 016@1.0.0 | 1080 | 2.66 | 5.61 | 108.73 |
| 084@1.0.0 | 1080 | 2.62 | 5.52 | 132.44 |
| 027@1.0.0 | 1080 | 2.57 | 5.38 | 154.26 |
| 025@1.0.0 | 1080 | 2.51 | 5.16 | 184.02 |
| 083@1.0.0 | 1080 | 2.35 | 5.35 | 107.84 |
| 002@1.0.0 | 1080 | 2.33 | 5.53 | 109.21 |
| EFRuP@1.0.0 | 1080 | 2.00 | 5.13 | 19.55 |
| 091@1.0.0 | 1080 | 0.16 | 0.22 | 9.79 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 6/s | 3.7 | 2.1 | 0.7 | 2.2 | 5.8 |
| 12/s | 3.5 | 2.3 | 0.7 | 2.9 | 6.5 |
| 18/s | 4.1 | 2.2 | 0.7 | 2.8 | 11.1 |
| 24/s | 7.5 | 2.3 | 0.7 | 8.4 | 18.0 |

```
TMS dataprep   │████████████████▋                       │ 7.50 ms
event-director │█████▏                                  │ 2.30 ms
typology-proc  │██████████████████▋                     │ 8.40 ms
TADProc        │████████████████████████████████████████│ 18.00 ms
```

Stages sum to **36.2 ms** against a **102.4 ms** mean round trip — **65 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-01-profile/metrics.json`. Raw evidence in `evidence/`.*
