# warm — warm after PG restart

### CPU per service, per transaction

![CPU per service, per transaction](charts/services.png)

### Memory per service (current vs peak)

![Memory per service (current vs peak)](charts/memory.png)

### Per-rule processing time

![Per-rule processing time](charts/rules.png)

### Pipeline stages (p95)

![Pipeline stages (p95)](charts/stages.png)

## Per-service milliseconds @ 20 txn/s

Round trip mean **47.4 ms**, completion **100.0 %**.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 20 % | ██░░░░░░░░ of 8 cores | 1.2 | | 85.34 |
| 33 rules (busiest: rule-007) | 5 % | █░░░░░░░░░ of 33 cores | — | | 79.87 |
| TADProc | 13 % | █░░░░░░░░░ of 4 cores | 9.4 | | 26.76 |
| event-director | 11 % | █░░░░░░░░░ of 4 cores | 2.0 | | 24.08 |
| PostgreSQL | — |   | — | | 22.28 |
| NATS | 2 % | ░░░░░░░░░░ of 16 cores | — | | 12.88 |
| Valkey | 17 % | ██░░░░░░░░ of 1 core | — | | 9.28 |
| TMS | 6 % | █░░░░░░░░░ of 2 cores | 3.4 | | 6.16 |
| event-flow | 4 % | ░░░░░░░░░░ of 1 core | — | | 2.32 |
| postgres | — |   | — | | 0.71 |
| hasura | — |   | — | | 0.70 |

Core host **36.7 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **85.2 messages in / 85.2 out per transaction**, **532 KB in / 532 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 20/s |
|---|---:|---:|
| typology-proc | 8 cores | 20 % |
| Valkey **(single-threaded)** | 1 core | 17 % |
| TADProc | 4 cores | 13 % |
| event-director | 4 cores | 11 % |
| TMS | 2 cores | 6 % |
| busiest rule | 1 core | 5 % |
| event-flow | 1 core | 4 % |
| NATS | 16 cores | 2 % |
| *core host overall* | 16 cores | 36.7 % |

| | 20/s |
|---|---:|
| round trip mean | 47 ms |
| completion | 100.0 % |
| SLA | ✅ |

**Breaking point: above 20 txn/s.** At that rate the most loaded service is **typology-proc at 20 % of its assigned CPU**.

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **20 txn/s** |
| Lossless throughput | 20 txn/s |
| Overall completion | 100.0 % (1200/1200) |
| pacs002 rows before run | 528,141 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 20/s | 19.98 | 1200 | 1200 | 100.0 % | **47.4** | 44.6 | 65.2 | 95.6 | ✅ pass |

## Per-service breakdown

Measured at **20 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **36.7 % busy** (63.3 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 85.34 ms
tadp-1     │████████████▌                           │ 26.76 ms
ed-1       │███████████▎                            │ 24.08 ms
nats-1     │██████                                  │ 12.88 ms
valkey-1   │████▍                                   │ 9.28 ms
tms-1      │██▉                                     │ 6.16 ms
rule-007-1 │█▎                                      │ 2.69 ms
rule-011-1 │█▎                                      │ 2.55 ms
rule-003-1 │█▎                                      │ 2.55 ms
rule-008-1 │█▏                                      │ 2.53 ms
rule-020-1 │█▏                                      │ 2.51 ms
rule-010-1 │█▏                                      │ 2.51 ms
rule-018-1 │█▏                                      │ 2.50 ms
rule-083-1 │█▏                                      │ 2.49 ms
…          │                                        │ 63.27 ms in 28 more
```

Total across all containers: **248.1 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **3.8 % busy** (96.2 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 22.28 ms
```

Total across all containers: **22.3 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 1200 transactions. Sum of means: **62.8 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 3.38 ms
074@1.0.0 │███████████████████████████▊            │ 2.35 ms
008@1.0.0 │██████████████████████████▊             │ 2.26 ms
020@1.0.0 │█████████████████████████▌              │ 2.15 ms
021@1.0.0 │████████████████████████▉               │ 2.10 ms
006@1.0.0 │████████████████████████▊               │ 2.09 ms
048@1.0.0 │████████████████████████▌               │ 2.07 ms
063@1.0.0 │████████████████████████                │ 2.02 ms
075@1.0.0 │███████████████████████▋                │ 2.00 ms
004@1.0.0 │███████████████████████▌                │ 1.98 ms
003@1.0.0 │███████████████████████▎                │ 1.97 ms
011@1.0.0 │███████████████████████▎                │ 1.96 ms
018@1.0.0 │███████████████████████                 │ 1.94 ms
054@1.0.0 │███████████████████████                 │ 1.94 ms
001@1.0.0 │██████████████████████▎                 │ 1.88 ms
…         │                                        │ 30.71 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 1200 | 3.38 | 5.18 | 114.66 |
| 074@1.0.0 | 1200 | 2.35 | 3.83 | 52.08 |
| 008@1.0.0 | 1200 | 2.26 | 3.42 | 45.13 |
| 020@1.0.0 | 1200 | 2.15 | 3.47 | 48.19 |
| 021@1.0.0 | 1200 | 2.10 | 3.27 | 62.01 |
| 006@1.0.0 | 1200 | 2.09 | 3.37 | 54.85 |
| 048@1.0.0 | 1200 | 2.07 | 3.28 | 48.20 |
| 063@1.0.0 | 1200 | 2.02 | 3.09 | 64.18 |
| 075@1.0.0 | 1200 | 2.00 | 3.22 | 63.21 |
| 004@1.0.0 | 1200 | 1.98 | 3.16 | 46.82 |
| 003@1.0.0 | 1200 | 1.97 | 3.32 | 51.49 |
| 011@1.0.0 | 1200 | 1.96 | 3.44 | 51.62 |
| 018@1.0.0 | 1200 | 1.94 | 3.03 | 54.14 |
| 054@1.0.0 | 1200 | 1.94 | 2.98 | 43.71 |
| 001@1.0.0 | 1200 | 1.88 | 2.90 | 61.26 |
| 044@1.0.0 | 1200 | 1.87 | 3.10 | 54.24 |
| 030@1.0.0 | 1200 | 1.86 | 3.10 | 57.87 |
| 010@1.0.0 | 1200 | 1.85 | 3.04 | 61.37 |
| 076@1.0.0 | 1200 | 1.84 | 2.96 | 70.01 |
| 028@1.0.0 | 1200 | 1.78 | 3.09 | 62.74 |
| 026@1.0.0 | 1200 | 1.74 | 2.85 | 46.35 |
| 078@1.0.0 | 1200 | 1.73 | 3.06 | 57.21 |
| 017@1.0.0 | 1200 | 1.72 | 2.61 | 77.22 |
| 090@1.0.0 | 1200 | 1.72 | 2.76 | 58.68 |
| 045@1.0.0 | 1200 | 1.71 | 2.74 | 42.70 |
| 024@1.0.0 | 1200 | 1.70 | 2.59 | 72.06 |
| 084@1.0.0 | 1200 | 1.70 | 3.04 | 44.85 |
| 083@1.0.0 | 1200 | 1.66 | 2.74 | 56.81 |
| 027@1.0.0 | 1200 | 1.65 | 2.78 | 52.23 |
| 025@1.0.0 | 1200 | 1.61 | 2.40 | 55.63 |
| 016@1.0.0 | 1200 | 1.61 | 2.52 | 42.02 |
| 002@1.0.0 | 1200 | 1.55 | 2.44 | 52.46 |
| EFRuP@1.0.0 | 1200 | 1.27 | 2.84 | 11.80 |
| 091@1.0.0 | 1200 | 0.13 | 0.19 | 0.62 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 20/s | 3.4 | 2.0 | 0.4 | 1.2 | 9.4 |

```
TMS dataprep   │██████████████▌                         │ 3.40 ms
event-director │████████▌                               │ 2.00 ms
typology-proc  │█████▏                                  │ 1.20 ms
TADProc        │████████████████████████████████████████│ 9.40 ms
```

Stages sum to **16.0 ms** against a **47.4 ms** mean round trip — **66 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-11-pgss/warm/metrics.json`. Raw evidence in `evidence/`.*
