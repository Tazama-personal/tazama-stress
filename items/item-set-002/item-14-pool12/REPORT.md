# item-14-pool12 — pool max 4 -> 12: is the bound the choke?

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

## Per-service milliseconds @ 30 txn/s

Round trip mean **178.3 ms**, completion **100.0 %**, compared against `item-12-choke` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| 33 rules (busiest: rule-007) | 11 % | █░░░░░░░░░ of 33 cores | — | | 120.55 +33% |
| typology-proc | 33 % | ███░░░░░░░ of 8 cores | 8.4 | +147% | 93.56 +2% |
| PostgreSQL | — |   | — | | 42.39 +68% |
| TADProc | 22 % | ██░░░░░░░░ of 4 cores | 51.4 | +64% | 30.30 +4% |
| event-director | 20 % | ██░░░░░░░░ of 4 cores | 2.4 | -4% | 27.95 +8% |
| NATS | 2 % | ░░░░░░░░░░ of 16 cores | — | | 12.61 · |
| TMS | 15 % | █░░░░░░░░░ of 2 cores | 10.0 | +35% | 10.43 +42% |
| Valkey | 23 % | ██░░░░░░░░ of 1 core | — | | 7.90 -2% |
| event-flow | 9 % | █░░░░░░░░░ of 1 core | — | | 3.21 +25% |
| postgres | — |   | — | | 0.53 · |
| hasura | — |   | — | | 0.49 · |

Core host **65.1 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **83.4 messages in / 83.4 out per transaction**, **529.3 KB in / 529.3 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 30/s | 36/s | 42/s |
|---|---:|---:|---:|---:|
| typology-proc | 8 cores | 33 % | 36 % | 34 % |
| event-director | 4 cores | 20 % | 23 % | 24 % |
| Valkey **(single-threaded)** | 1 core | 23 % | 25 % | 23 % |
| TADProc | 4 cores | 22 % | 25 % | 17 % |
| TMS | 2 cores | 15 % | 15 % | 14 % |
| busiest rule | 1 core | 11 % | 11 % | 14 % |
| event-flow | 1 core | 9 % | 8 % | 10 % |
| NATS | 16 cores | 2 % | 3 % | 3 % |
| *core host overall* | 16 cores | 65.1 % | 66.4 % | 67.6 % |

| | 30/s | 36/s | 42/s |
|---|---:|---:|---:|
| round trip mean | 178 ms | 128 ms | 39413 ms |
| completion | 100.0 % | 100.0 % | 97.1 % |
| SLA | ❌ | ❌ | ❌ |

**No rate met the SLA.**

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **0 txn/s** |
| Lossless throughput | 36 txn/s |
| Overall completion | 98.9 % (9610/9720) |
| pacs002 rows before run | 557,800 |
| Valkey fan-in leaks | 134 |
| Postgres "too many clients" | 211 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 30/s | 29.94 | 2700 | 2700 | 100.0 % | **178.3** | 76.8 | 1245.9 | 1651.8 | ❌ fail |
| 36/s | 35.93 | 3240 | 3240 | 100.0 % | **127.9** | 96.5 | 305.1 | 562.1 | ❌ fail |
| 42/s | 41.92 | 3780 | 3670 | 97.1 % | **39413.0** | 16686.9 | 93575.0 | 95649.5 | ❌ fail |

## Per-service breakdown

Measured at **36 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **66.4 % busy** (33.6 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 83.31 ms
tadp-1     │█████████████▋                          │ 28.30 ms
ed-1       │████████████▊                           │ 26.50 ms
nats-1     │█████▌                                  │ 11.56 ms
tms-1      │████▏                                   │ 8.55 ms
valkey-1   │███▍                                    │ 7.14 ms
rule-063-1 │█▌                                      │ 3.04 ms
rule-020-1 │█▌                                      │ 3.04 ms
rule-054-1 │█▌                                      │ 3.02 ms
rule-010-1 │█▌                                      │ 3.01 ms
rule-048-1 │█▌                                      │ 3.01 ms
rule-011-1 │█▌                                      │ 3.00 ms
rule-075-1 │█▍                                      │ 2.98 ms
rule-007-1 │█▍                                      │ 2.93 ms
…          │                                        │ 66.93 ms in 28 more
```

Total across all containers: **256.3 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **13.9 % busy** (86.1 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 57.55 ms
```

Total across all containers: **57.5 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 3240 transactions. Sum of means: **131.1 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 5.95 ms
020@1.0.0 │██████████████████████████████████████  │ 5.66 ms
048@1.0.0 │████████████████████████████████████▋   │ 5.44 ms
021@1.0.0 │████████████████████████████████████▌   │ 5.43 ms
063@1.0.0 │███████████████████████████████████▎    │ 5.25 ms
074@1.0.0 │███████████████████████████████████▏    │ 5.23 ms
054@1.0.0 │██████████████████████████████████▉     │ 5.19 ms
006@1.0.0 │█████████████████████████████████▋      │ 5.00 ms
075@1.0.0 │█████████████████████████████████▌      │ 4.98 ms
018@1.0.0 │████████████████████████████████▍       │ 4.81 ms
003@1.0.0 │█████████████████████████████▏          │ 4.34 ms
011@1.0.0 │████████████████████████████            │ 4.17 ms
004@1.0.0 │████████████████████████████            │ 4.17 ms
010@1.0.0 │██████████████████████████▊             │ 3.98 ms
001@1.0.0 │██████████████████████████▍             │ 3.93 ms
…         │                                        │ 57.60 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 3240 | 5.95 | 10.78 | 381.60 |
| 020@1.0.0 | 3240 | 5.66 | 9.41 | 167.68 |
| 048@1.0.0 | 3240 | 5.44 | 9.32 | 180.15 |
| 021@1.0.0 | 3240 | 5.43 | 9.27 | 126.22 |
| 063@1.0.0 | 3240 | 5.25 | 8.96 | 184.36 |
| 074@1.0.0 | 3240 | 5.23 | 9.11 | 171.40 |
| 054@1.0.0 | 3240 | 5.19 | 9.06 | 105.08 |
| 006@1.0.0 | 3240 | 5.00 | 8.46 | 109.70 |
| 075@1.0.0 | 3240 | 4.98 | 8.56 | 175.99 |
| 018@1.0.0 | 3240 | 4.81 | 8.23 | 212.32 |
| 003@1.0.0 | 3240 | 4.34 | 7.92 | 156.60 |
| 011@1.0.0 | 3240 | 4.17 | 8.04 | 217.78 |
| 004@1.0.0 | 3240 | 4.17 | 7.68 | 177.79 |
| 010@1.0.0 | 3240 | 3.98 | 7.69 | 207.73 |
| 001@1.0.0 | 3240 | 3.93 | 7.41 | 86.19 |
| 026@1.0.0 | 3240 | 3.78 | 7.23 | 181.75 |
| 090@1.0.0 | 3240 | 3.78 | 7.55 | 234.76 |
| 024@1.0.0 | 3240 | 3.75 | 7.28 | 132.22 |
| 008@1.0.0 | 3240 | 3.54 | 6.99 | 171.15 |
| 076@1.0.0 | 3240 | 3.44 | 6.68 | 185.65 |
| 016@1.0.0 | 3240 | 3.43 | 6.63 | 202.40 |
| 017@1.0.0 | 3240 | 3.40 | 6.85 | 172.70 |
| 027@1.0.0 | 3240 | 3.31 | 6.73 | 164.40 |
| 030@1.0.0 | 3240 | 3.21 | 6.35 | 167.57 |
| 025@1.0.0 | 3240 | 3.21 | 6.61 | 146.40 |
| 044@1.0.0 | 3240 | 3.17 | 6.26 | 146.50 |
| 045@1.0.0 | 3240 | 3.15 | 6.36 | 157.42 |
| 028@1.0.0 | 3240 | 3.13 | 6.33 | 243.80 |
| 002@1.0.0 | 3240 | 2.84 | 6.16 | 133.90 |
| 078@1.0.0 | 3240 | 2.80 | 6.11 | 148.90 |
| 084@1.0.0 | 3240 | 2.73 | 6.07 | 155.95 |
| 083@1.0.0 | 3240 | 2.61 | 5.88 | 94.26 |
| EFRuP@1.0.0 | 3240 | 2.19 | 6.59 | 23.70 |
| 091@1.0.0 | 3240 | 0.15 | 0.22 | 7.11 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 30/s | 10.0 | 2.4 | 0.6 | 8.4 | 51.4 |
| 36/s | 9.4 | 2.8 | 0.7 | 8.8 | 46.8 |
| 42/s | 9.6 | 2.2 | 5.1 | 26.3 | 41.4 |

```
TMS dataprep   │████████                                │ 9.40 ms
event-director │██▍                                     │ 2.80 ms
typology-proc  │███████▌                                │ 8.80 ms
TADProc        │████████████████████████████████████████│ 46.80 ms
```

Stages sum to **67.8 ms** against a **127.9 ms** mean round trip — **47 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-12-choke`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 30/s | 81.4 ms | 178.3 ms | +119 % ❌ |
| 36/s | 260.7 ms | 127.9 ms | -51 % ✅ |
| 42/s | 1327.7 ms | 39413.0 ms | +2869 % ❌ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-14-pool12/metrics.json`. Raw evidence in `evidence/`.*
