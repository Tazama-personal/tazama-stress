# item-05-tp-slim — TP slim map to TADProc: less allocation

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

Round trip mean **61.8 ms**, completion **100.0 %**, compared against `item-04-stall-hunt` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 22 % | ██░░░░░░░░ of 8 cores | 2.5 | | 149.85 |
| 33 rules (busiest: rule-007) | 4 % | ░░░░░░░░░░ of 33 cores | — | | 96.81 |
| TADProc | 11 % | █░░░░░░░░░ of 4 cores | 6.3 | | 38.27 |
| event-director | 8 % | █░░░░░░░░░ of 4 cores | 2.3 | | 27.93 |
| PostgreSQL | — |   | — | | 22.40 |
| NATS | 20 % | ██░░░░░░░░ of 1 core | — | | 17.66 |
| Valkey | 15 % | ██░░░░░░░░ of 1 core | — | | 13.33 |
| TMS | 4 % | ░░░░░░░░░░ of 2 cores | 4.0 | | 7.10 |
| event-flow | 3 % | ░░░░░░░░░░ of 1 core | — | | 2.85 |
| postgres | — |   | — | | 1.25 |
| hasura | — |   | — | | 1.10 |
| pgadmin | — |   | — | | 0.06 |

Core host **32.6 % busy**, run queue **2**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **557.6 KB in / 557.6 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 12/s | 18/s |
|---|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 20 % | 30 % |
| typology-proc | 8 cores | 22 % | 27 % |
| Valkey **(single-threaded)** | 1 core | 15 % | 19 % |
| TADProc | 4 cores | 11 % | 16 % |
| event-director | 4 cores | 8 % | 11 % |
| TMS | 2 cores | 4 % | 6 % |
| busiest rule | 1 core | 4 % | 6 % |
| event-flow | 1 core | 3 % | 5 % |
| *core host overall* | 16 cores | 32.6 % | 43 % |

| | 12/s | 18/s |
|---|---:|---:|
| round trip mean | 62 ms | 63 ms |
| completion | 100.0 % | 100.0 % |
| SLA | ❌ | ❌ |

**No rate met the SLA.**

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **0 txn/s** |
| Lossless throughput | 18 txn/s |
| Overall completion | 100.0 % (2700/2700) |
| pacs002 rows before run | 490,581 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 12/s | 11.99 | 1080 | 1080 | 100.0 % | **61.8** | 58.0 | 87.3 | 116.4 | ❌ fail |
| 18/s | 17.97 | 1620 | 1620 | 100.0 % | **63.4** | 57.8 | 94.0 | 136.7 | ❌ fail |

## Per-service breakdown

Measured at **18 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **43.0 % busy** (57.0 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 124.99 ms
tadp-1     │████████████▏                           │ 37.72 ms
ed-1       │████████▍                               │ 26.14 ms
nats-1     │█████▌                                  │ 17.24 ms
valkey-1   │███▌                                    │ 11.02 ms
tms-1      │██▎                                     │ 7.15 ms
rule-007-1 │█                                       │ 3.21 ms
rule-011-1 │█                                       │ 3.02 ms
rule-020-1 │█                                       │ 3.02 ms
rule-010-1 │█                                       │ 3.00 ms
rule-048-1 │█                                       │ 2.97 ms
rule-054-1 │█                                       │ 2.95 ms
rule-075-1 │█                                       │ 2.93 ms
rule-003-1 │▉                                       │ 2.88 ms
…          │                                        │ 72.91 ms in 28 more
```

Total across all containers: **321.2 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **3.9 % busy** (96.1 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 27.12 ms
```

Total across all containers: **27.1 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 1620 transactions. Sum of means: **87 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.38 ms
021@1.0.0 │███████████████████████████████▊        │ 3.48 ms
074@1.0.0 │███████████████████████████████         │ 3.40 ms
048@1.0.0 │█████████████████████████████▉          │ 3.27 ms
020@1.0.0 │█████████████████████████████▊          │ 3.26 ms
075@1.0.0 │████████████████████████████▉           │ 3.16 ms
006@1.0.0 │████████████████████████████▊           │ 3.15 ms
063@1.0.0 │███████████████████████████▋            │ 3.02 ms
054@1.0.0 │███████████████████████████▍            │ 3.00 ms
018@1.0.0 │███████████████████████████▏            │ 2.97 ms
008@1.0.0 │█████████████████████████▉              │ 2.83 ms
011@1.0.0 │█████████████████████████▍              │ 2.78 ms
003@1.0.0 │████████████████████████▌               │ 2.69 ms
004@1.0.0 │████████████████████████▎               │ 2.65 ms
010@1.0.0 │████████████████████████▎               │ 2.65 ms
…         │                                        │ 40.34 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 1620 | 4.38 | 8.28 | 168.67 |
| 021@1.0.0 | 1620 | 3.48 | 6.38 | 210.24 |
| 074@1.0.0 | 1620 | 3.40 | 6.31 | 84.40 |
| 048@1.0.0 | 1620 | 3.27 | 6.10 | 114.60 |
| 020@1.0.0 | 1620 | 3.26 | 6.07 | 87.32 |
| 075@1.0.0 | 1620 | 3.16 | 5.85 | 71.10 |
| 006@1.0.0 | 1620 | 3.15 | 6.11 | 90.86 |
| 063@1.0.0 | 1620 | 3.02 | 5.30 | 75.66 |
| 054@1.0.0 | 1620 | 3.00 | 5.57 | 60.45 |
| 018@1.0.0 | 1620 | 2.97 | 5.76 | 73.01 |
| 008@1.0.0 | 1620 | 2.83 | 5.46 | 64.07 |
| 011@1.0.0 | 1620 | 2.78 | 5.57 | 93.36 |
| 003@1.0.0 | 1620 | 2.69 | 5.35 | 93.32 |
| 004@1.0.0 | 1620 | 2.65 | 5.20 | 87.60 |
| 010@1.0.0 | 1620 | 2.65 | 4.95 | 100.47 |
| 076@1.0.0 | 1620 | 2.54 | 5.24 | 98.41 |
| 001@1.0.0 | 1620 | 2.53 | 4.81 | 87.37 |
| 030@1.0.0 | 1620 | 2.52 | 5.20 | 72.41 |
| 044@1.0.0 | 1620 | 2.48 | 5.11 | 103.63 |
| 045@1.0.0 | 1620 | 2.40 | 5.04 | 78.35 |
| 028@1.0.0 | 1620 | 2.39 | 5.25 | 69.65 |
| 078@1.0.0 | 1620 | 2.32 | 5.08 | 81.45 |
| 026@1.0.0 | 1620 | 2.22 | 4.44 | 73.75 |
| 027@1.0.0 | 1620 | 2.20 | 4.54 | 106.72 |
| 017@1.0.0 | 1620 | 2.15 | 3.97 | 85.05 |
| 090@1.0.0 | 1620 | 2.15 | 4.48 | 39.82 |
| 084@1.0.0 | 1620 | 2.14 | 4.37 | 101.75 |
| 016@1.0.0 | 1620 | 2.10 | 3.60 | 71.47 |
| 083@1.0.0 | 1620 | 2.09 | 4.33 | 70.77 |
| 024@1.0.0 | 1620 | 2.04 | 3.53 | 113.32 |
| 025@1.0.0 | 1620 | 2.02 | 3.67 | 92.41 |
| EFRuP@1.0.0 | 1620 | 1.95 | 5.00 | 18.11 |
| 002@1.0.0 | 1620 | 1.94 | 3.65 | 67.21 |
| 091@1.0.0 | 1620 | 0.15 | 0.23 | 2.00 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 12/s | 4.0 | 2.3 | 0.8 | 2.5 | 6.3 |
| 18/s | 5.0 | 2.3 | 0.7 | 2.1 | 9.9 |

```
TMS dataprep   │████████████████████▎                   │ 5.00 ms
event-director │█████████▎                              │ 2.30 ms
typology-proc  │████████▌                               │ 2.10 ms
TADProc        │████████████████████████████████████████│ 9.90 ms
```

Stages sum to **19.3 ms** against a **63.4 ms** mean round trip — **70 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-04-stall-hunt`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 18/s | 63.1 ms | 63.4 ms | +0 % · |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-05-tp-slim/metrics.json`. Raw evidence in `evidence/`.*
