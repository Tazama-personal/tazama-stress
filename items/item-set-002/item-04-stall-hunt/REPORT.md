# item-04-stall-hunt — catch the stall: 18 txn/s with PG slow-query logging

### CPU per service, per transaction

![CPU per service, per transaction](charts/services.png)

### Memory per service (current vs peak)

![Memory per service (current vs peak)](charts/memory.png)

### Per-rule processing time

![Per-rule processing time](charts/rules.png)

### Pipeline stages (p95)

![Pipeline stages (p95)](charts/stages.png)

## Per-service milliseconds @ 18 txn/s

Round trip mean **63.1 ms**, completion **100.0 %**, compared against `item-03-confirm` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 25 % | ███░░░░░░░ of 8 cores | 2.6 | -32% | 116.51 -5% |
| 33 rules (busiest: rule-007) | 5 % | █░░░░░░░░░ of 33 cores | — | | 87.58 |
| TADProc | 22 % | ██░░░░░░░░ of 4 cores | 8.6 | -3% | 51.07 -6% |
| event-director | 11 % | █░░░░░░░░░ of 4 cores | 2.4 | +9% | 25.41 -5% |
| PostgreSQL | — |   | — | | 22.75 -7% |
| NATS | 30 % | ███░░░░░░░ of 1 core | — | | 17.68 · |
| Valkey | 18 % | ██░░░░░░░░ of 1 core | — | | 10.74 · |
| TMS | 6 % | █░░░░░░░░░ of 2 cores | 4.0 | -7% | 6.84 -6% |
| event-flow | 5 % | ░░░░░░░░░░ of 1 core | — | | 2.64 · |
| postgres | — |   | — | | 0.91 -8% |
| hasura | — |   | — | | 0.77 -15% |

Core host **42.7 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 18/s |
|---|---:|---:|
| NATS **(single-threaded)** | 1 core | 30 % |
| typology-proc | 8 cores | 25 % |
| TADProc | 4 cores | 22 % |
| Valkey **(single-threaded)** | 1 core | 18 % |
| event-director | 4 cores | 11 % |
| TMS | 2 cores | 6 % |
| busiest rule | 1 core | 5 % |
| event-flow | 1 core | 5 % |
| *core host overall* | 16 cores | 42.7 % |

| | 18/s |
|---|---:|
| round trip mean | 63 ms |
| completion | 100.0 % |
| SLA | ❌ |

**No rate met the SLA.**

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **0 txn/s** (-12 vs item-03-confirm) |
| Lossless throughput | 18 txn/s |
| Overall completion | 100.0 % (1620/1620) |
| pacs002 rows before run | 488,809 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 18/s | 18.01 | 1620 | 1620 | 100.0 % | **63.1** | 58.0 | 96.0 | 141.6 | ❌ fail |

## Per-service breakdown

Measured at **18 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **42.7 % busy** (57.3 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 116.51 ms
tadp-1     │█████████████████▌                      │ 51.07 ms
ed-1       │████████▊                               │ 25.41 ms
nats-1     │██████▏                                 │ 17.68 ms
valkey-1   │███▋                                    │ 10.74 ms
tms-1      │██▍                                     │ 6.84 ms
rule-007-1 │█                                       │ 3.03 ms
rule-048-1 │█                                       │ 2.94 ms
rule-010-1 │█                                       │ 2.90 ms
rule-076-1 │█                                       │ 2.76 ms
rule-020-1 │█                                       │ 2.76 ms
rule-011-1 │█                                       │ 2.76 ms
rule-001-1 │█                                       │ 2.75 ms
rule-074-1 │▉                                       │ 2.72 ms
…          │                                        │ 69.28 ms in 28 more
```

Total across all containers: **320.2 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **3.3 % busy** (96.7 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 22.75 ms
```

Total across all containers: **22.8 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 1620 transactions. Sum of means: **73.9 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 3.89 ms
074@1.0.0 │████████████████████████████▊           │ 2.79 ms
008@1.0.0 │████████████████████████████▍           │ 2.76 ms
006@1.0.0 │██████████████████████████▌             │ 2.58 ms
021@1.0.0 │█████████████████████████▉              │ 2.52 ms
020@1.0.0 │█████████████████████████▊              │ 2.51 ms
075@1.0.0 │█████████████████████████▋              │ 2.50 ms
048@1.0.0 │█████████████████████████▌              │ 2.48 ms
003@1.0.0 │████████████████████████▌               │ 2.39 ms
054@1.0.0 │████████████████████████▍               │ 2.38 ms
001@1.0.0 │████████████████████████▏               │ 2.35 ms
063@1.0.0 │███████████████████████▉                │ 2.32 ms
018@1.0.0 │███████████████████████▊                │ 2.31 ms
004@1.0.0 │███████████████████████▌                │ 2.29 ms
010@1.0.0 │██████████████████████▌                 │ 2.18 ms
…         │                                        │ 35.65 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 1620 | 3.89 | 7.14 | 117.89 |
| 074@1.0.0 | 1620 | 2.79 | 5.24 | 75.48 |
| 008@1.0.0 | 1620 | 2.76 | 5.06 | 210.50 |
| 006@1.0.0 | 1620 | 2.58 | 4.68 | 210.30 |
| 021@1.0.0 | 1620 | 2.52 | 4.70 | 77.66 |
| 020@1.0.0 | 1620 | 2.51 | 4.72 | 55.63 |
| 075@1.0.0 | 1620 | 2.50 | 5.00 | 50.68 |
| 048@1.0.0 | 1620 | 2.48 | 4.43 | 69.23 |
| 003@1.0.0 | 1620 | 2.39 | 4.62 | 76.02 |
| 054@1.0.0 | 1620 | 2.38 | 3.98 | 94.91 |
| 001@1.0.0 | 1620 | 2.35 | 4.74 | 75.77 |
| 063@1.0.0 | 1620 | 2.32 | 4.06 | 49.09 |
| 018@1.0.0 | 1620 | 2.31 | 4.52 | 54.10 |
| 004@1.0.0 | 1620 | 2.29 | 4.39 | 45.38 |
| 010@1.0.0 | 1620 | 2.18 | 3.87 | 89.16 |
| 030@1.0.0 | 1620 | 2.18 | 4.23 | 48.08 |
| 011@1.0.0 | 1620 | 2.17 | 4.33 | 58.44 |
| 028@1.0.0 | 1620 | 2.17 | 4.03 | 210.56 |
| 044@1.0.0 | 1620 | 2.15 | 4.28 | 63.95 |
| 045@1.0.0 | 1620 | 2.13 | 4.65 | 72.44 |
| 076@1.0.0 | 1620 | 2.10 | 3.68 | 75.69 |
| 026@1.0.0 | 1620 | 2.01 | 3.66 | 81.73 |
| 078@1.0.0 | 1620 | 2.00 | 3.76 | 76.17 |
| 090@1.0.0 | 1620 | 1.98 | 3.64 | 78.49 |
| 027@1.0.0 | 1620 | 1.94 | 3.63 | 69.28 |
| 084@1.0.0 | 1620 | 1.91 | 3.84 | 46.20 |
| 024@1.0.0 | 1620 | 1.89 | 3.19 | 71.80 |
| 016@1.0.0 | 1620 | 1.89 | 3.12 | 71.67 |
| 083@1.0.0 | 1620 | 1.87 | 3.42 | 75.79 |
| 017@1.0.0 | 1620 | 1.85 | 3.11 | 75.39 |
| 025@1.0.0 | 1620 | 1.80 | 2.94 | 72.14 |
| EFRuP@1.0.0 | 1620 | 1.75 | 4.73 | 16.12 |
| 002@1.0.0 | 1620 | 1.72 | 3.02 | 34.09 |
| 091@1.0.0 | 1620 | 0.15 | 0.21 | 2.66 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 18/s | 4.0 | 2.4 | 0.6 | 2.6 | 8.6 |

```
TMS dataprep   │██████████████████▋                     │ 4.00 ms
event-director │███████████▏                            │ 2.40 ms
typology-proc  │████████████▏                           │ 2.60 ms
TADProc        │████████████████████████████████████████│ 8.60 ms
```

Stages sum to **17.6 ms** against a **63.1 ms** mean round trip — **72 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

> ⚠ Above ~70 % unattributed with nothing saturated, the cost is usually in-process work no stage timer covers. That signature is how the APM agent was found.

## Against `item-03-confirm`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 18/s | 73.5 ms | 63.1 ms | -14 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-04-stall-hunt/metrics.json`. Raw evidence in `evidence/`.*
