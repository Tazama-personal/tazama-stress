# item-02-valkey-nosave — Valkey RDB snapshotting off

### Latency vs arrival rate

![Latency vs arrival rate](charts/latency.png)

### CPU per service, per transaction

![CPU per service, per transaction](charts/services.png)

### Memory per service (current vs peak)

![Memory per service (current vs peak)](charts/memory.png)

### Per-rule processing time

![Per-rule processing time](charts/rules.png)

### Pipeline stages (p95)

![Pipeline stages (p95)](charts/stages.png)

## Per-service milliseconds @ 12 txn/s

Round trip mean **63.2 ms**, completion **100.0 %**, compared against `item-01-profile` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 18 % | ██░░░░░░░░ of 8 cores | 2.5 | -14% | 128.68 -3% |
| 33 rules (busiest: rule-007) | 4 % | ░░░░░░░░░░ of 33 cores | — | | 94.34 |
| TADProc | 15 % | ██░░░░░░░░ of 4 cores | 6.8 | +5% | 56.09 · |
| event-director | 8 % | █░░░░░░░░░ of 4 cores | 2.7 | +17% | 29.81 · |
| PostgreSQL | — |   | — | | 23.95 -10% |
| NATS | 20 % | ██░░░░░░░░ of 1 core | — | | 18.35 -2% |
| Valkey | 15 % | █░░░░░░░░░ of 1 core | — | | 13.65 -23% |
| TMS | 4 % | ░░░░░░░░░░ of 2 cores | 3.4 | -3% | 7.19 -30% |
| event-flow | 3 % | ░░░░░░░░░░ of 1 core | — | | 2.76 · |
| postgres | — |   | — | | 1.33 -4% |
| hasura | — |   | — | | 1.11 -15% |
| pgadmin | — |   | — | | 0.05 -17% |

Core host **30.2 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 10 % | 20 % | 27 % | 35 % |
| typology-proc | 8 cores | 10 % | 18 % | 24 % | 30 % |
| TADProc | 4 cores | 8 % | 15 % | 21 % | 28 % |
| Valkey **(single-threaded)** | 1 core | 11 % | 15 % | 17 % | 20 % |
| event-director | 4 cores | 4 % | 8 % | 11 % | 14 % |
| TMS | 2 cores | 2 % | 4 % | 8 % | 9 % |
| busiest rule | 1 core | 2 % | 4 % | 5 % | 7 % |
| event-flow | 1 core | 1 % | 3 % | 4 % | 5 % |
| *core host overall* | 16 cores | 16.7 % | 30.2 % | 40.6 % | 52.3 % |

| | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|
| round trip mean | 63 ms | 63 ms | 66 ms | 81 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % |
| SLA | ✅ | ✅ | ❌ | ❌ |

**Breaking point: above 12 txn/s.** At that rate the most loaded service is **NATS at 20 % of its assigned CPU** — and it is single-threaded, so it cannot be given more.

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **12 txn/s** |
| Lossless throughput | 24 txn/s |
| Overall completion | 100.0 % (2700/2700) |
| pacs002 rows before run | 483,439 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 6/s | 6.02 | 270 | 270 | 100.0 % | **63.1** | 59.4 | 89.3 | 116.8 | ✅ pass |
| 12/s | 11.98 | 540 | 540 | 100.0 % | **63.2** | 60.2 | 90.8 | 117.3 | ✅ pass |
| 18/s | 17.97 | 810 | 810 | 100.0 % | **65.5** | 57.3 | 110.3 | 240.0 | ❌ fail |
| 24/s | 23.95 | 1080 | 1080 | 100.0 % | **80.7** | 65.2 | 167.9 | 278.5 | ❌ fail |

## Per-service breakdown

Measured at **24 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **52.3 % busy** (47.7 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 109.88 ms
tadp-1     │██████████████████▎                     │ 50.27 ms
ed-1       │█████████▌                              │ 26.18 ms
nats-1     │█████▊                                  │ 15.72 ms
valkey-1   │███▍                                    │ 9.12 ms
tms-1      │███                                     │ 8.39 ms
rule-020-1 │█▏                                      │ 3.13 ms
rule-007-1 │█▏                                      │ 2.96 ms
rule-011-1 │█▏                                      │ 2.96 ms
rule-075-1 │█                                       │ 2.88 ms
rule-010-1 │█                                       │ 2.88 ms
rule-048-1 │█                                       │ 2.87 ms
rule-003-1 │█                                       │ 2.80 ms
rule-028-1 │█                                       │ 2.75 ms
…          │                                        │ 68.56 ms in 28 more
```

Total across all containers: **311.4 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **5.4 % busy** (94.6 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 30.85 ms
```

Total across all containers: **30.9 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 1080 transactions. Sum of means: **89.3 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.33 ms
020@1.0.0 │██████████████████████████████████      │ 3.69 ms
074@1.0.0 │███████████████████████████████▎        │ 3.38 ms
021@1.0.0 │███████████████████████████████▎        │ 3.38 ms
054@1.0.0 │███████████████████████████████▏        │ 3.37 ms
048@1.0.0 │███████████████████████████████         │ 3.36 ms
075@1.0.0 │██████████████████████████████▌         │ 3.30 ms
006@1.0.0 │█████████████████████████████▉          │ 3.24 ms
063@1.0.0 │█████████████████████████████           │ 3.13 ms
018@1.0.0 │███████████████████████████▋            │ 2.99 ms
008@1.0.0 │███████████████████████████▌            │ 2.98 ms
004@1.0.0 │██████████████████████████              │ 2.82 ms
026@1.0.0 │█████████████████████████▊              │ 2.79 ms
001@1.0.0 │████████████████████████▋               │ 2.67 ms
011@1.0.0 │████████████████████████▋               │ 2.66 ms
…         │                                        │ 41.25 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 1080 | 4.33 | 7.92 | 151.54 |
| 020@1.0.0 | 1080 | 3.69 | 5.79 | 120.10 |
| 074@1.0.0 | 1080 | 3.38 | 6.30 | 64.39 |
| 021@1.0.0 | 1080 | 3.38 | 6.08 | 113.33 |
| 054@1.0.0 | 1080 | 3.37 | 5.42 | 123.90 |
| 048@1.0.0 | 1080 | 3.36 | 6.25 | 81.75 |
| 075@1.0.0 | 1080 | 3.30 | 6.00 | 104.26 |
| 006@1.0.0 | 1080 | 3.24 | 6.37 | 55.42 |
| 063@1.0.0 | 1080 | 3.13 | 5.75 | 58.12 |
| 018@1.0.0 | 1080 | 2.99 | 5.59 | 100.71 |
| 008@1.0.0 | 1080 | 2.98 | 5.46 | 112.23 |
| 004@1.0.0 | 1080 | 2.82 | 5.61 | 107.08 |
| 026@1.0.0 | 1080 | 2.79 | 4.97 | 125.89 |
| 001@1.0.0 | 1080 | 2.67 | 5.21 | 91.84 |
| 011@1.0.0 | 1080 | 2.66 | 5.09 | 106.17 |
| 003@1.0.0 | 1080 | 2.59 | 5.16 | 59.99 |
| 010@1.0.0 | 1080 | 2.58 | 4.98 | 45.49 |
| 076@1.0.0 | 1080 | 2.49 | 4.51 | 78.53 |
| 030@1.0.0 | 1080 | 2.46 | 5.26 | 77.21 |
| 045@1.0.0 | 1080 | 2.43 | 4.33 | 119.51 |
| 016@1.0.0 | 1080 | 2.42 | 4.36 | 86.64 |
| 044@1.0.0 | 1080 | 2.40 | 5.09 | 54.67 |
| 028@1.0.0 | 1080 | 2.38 | 4.73 | 105.23 |
| 024@1.0.0 | 1080 | 2.37 | 4.76 | 82.12 |
| 017@1.0.0 | 1080 | 2.31 | 4.14 | 108.22 |
| 025@1.0.0 | 1080 | 2.26 | 4.36 | 88.22 |
| 078@1.0.0 | 1080 | 2.22 | 4.71 | 61.95 |
| 084@1.0.0 | 1080 | 2.18 | 4.29 | 128.81 |
| 090@1.0.0 | 1080 | 2.15 | 4.59 | 62.26 |
| 027@1.0.0 | 1080 | 2.10 | 4.38 | 59.93 |
| 002@1.0.0 | 1080 | 2.04 | 3.50 | 123.35 |
| 083@1.0.0 | 1080 | 1.98 | 4.04 | 42.55 |
| EFRuP@1.0.0 | 1080 | 1.72 | 5.02 | 11.32 |
| 091@1.0.0 | 1080 | 0.17 | 0.22 | 31.02 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 6/s | 3.1 | 2.4 | 0.7 | 2.9 | 5.7 |
| 12/s | 3.4 | 2.7 | 0.7 | 2.5 | 6.8 |
| 18/s | 4.4 | 2.1 | 0.6 | 3.0 | 7.5 |
| 24/s | 6.5 | 2.2 | 0.6 | 4.0 | 15.0 |

```
TMS dataprep   │█████████████████▍                      │ 6.50 ms
event-director │█████▉                                  │ 2.20 ms
typology-proc  │██████████▋                             │ 4.00 ms
TADProc        │████████████████████████████████████████│ 15.00 ms
```

Stages sum to **27.7 ms** against a **80.7 ms** mean round trip — **66 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-01-profile`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 6/s | 65.5 ms | 63.1 ms | -4 % · |
| 12/s | 68.0 ms | 63.2 ms | -7 % ✅ |
| 18/s | 69.0 ms | 65.5 ms | -5 % ✅ |
| 24/s | 102.4 ms | 80.7 ms | -21 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-02-valkey-nosave/metrics.json`. Raw evidence in `evidence/`.*
