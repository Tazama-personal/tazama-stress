# item-07-batching — TP+TADProc batching: 31 messages -> 1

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

## Per-service milliseconds @ 18 txn/s

Round trip mean **57.9 ms**, completion **100.0 %**, compared against `item-06-p99-ceiling` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 24 % | ██░░░░░░░░ of 8 cores | 1.9 | · | 110.43 -10% |
| 33 rules (busiest: rule-007) | 5 % | █░░░░░░░░░ of 33 cores | — | | 86.96 -5% |
| TADProc | 14 % | █░░░░░░░░░ of 4 cores | 15.3 | +101% | 31.78 -16% |
| event-director | 11 % | █░░░░░░░░░ of 4 cores | 2.2 | -8% | 26.23 -4% |
| PostgreSQL | — |   | — | | 22.53 · |
| NATS | 24 % | ██░░░░░░░░ of 1 core | — | | 13.74 -23% |
| Valkey | 17 % | ██░░░░░░░░ of 1 core | — | | 10.00 -10% |
| TMS | 8 % | █░░░░░░░░░ of 2 cores | 4.6 | +5% | 8.82 -3% |
| event-flow | 4 % | ░░░░░░░░░░ of 1 core | — | | 2.56 -5% |
| postgres | — |   | — | | 0.83 -7% |
| hasura | — |   | — | | 0.75 -17% |

Core host **38.8 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **84.9 messages in / 84.9 out per transaction**, **531.6 KB in / 531.6 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 18/s | 24/s | 30/s |
|---|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 24 % | 32 % | 36 % |
| typology-proc | 8 cores | 24 % | 28 % | 33 % |
| Valkey **(single-threaded)** | 1 core | 17 % | 21 % | 23 % |
| TADProc | 4 cores | 14 % | 18 % | 22 % |
| event-director | 4 cores | 11 % | 15 % | 19 % |
| TMS | 2 cores | 8 % | 10 % | 11 % |
| busiest rule | 1 core | 5 % | 7 % | 11 % |
| event-flow | 1 core | 4 % | 6 % | 7 % |
| *core host overall* | 16 cores | 38.8 % | 49.7 % | 59.1 % |

| | 18/s | 24/s | 30/s |
|---|---:|---:|---:|
| round trip mean | 58 ms | 69 ms | 90 ms |
| completion | 100.0 % | 100.0 % | 100.0 % |
| SLA | ✅ | ❌ | ❌ |

**Breaking point: above 18 txn/s.** At that rate the most loaded service is **typology-proc at 24 % of its assigned CPU**.

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **18 txn/s** (+0 vs item-06-p99-ceiling) |
| Lossless throughput | 30 txn/s |
| Overall completion | 100.0 % (6480/6480) |
| pacs002 rows before run | 503,321 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 18/s | 18.01 | 1620 | 1620 | 100.0 % | **57.9** | 49.7 | 100.4 | 170.8 | ✅ pass |
| 24/s | 23.96 | 2160 | 2160 | 100.0 % | **69.0** | 58.1 | 122.0 | 209.8 | ❌ fail |
| 30/s | 29.95 | 2700 | 2700 | 100.0 % | **90.3** | 76.4 | 165.2 | 358.2 | ❌ fail |

## Per-service breakdown

Measured at **30 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **59.1 % busy** (40.9 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 93.23 ms
tadp-1     │█████████████                           │ 30.37 ms
ed-1       │███████████▍                            │ 26.53 ms
nats-1     │█████▍                                  │ 12.50 ms
valkey-1   │███▌                                    │ 8.21 ms
tms-1      │███▍                                    │ 7.83 ms
rule-054-1 │█▋                                      │ 3.68 ms
rule-010-1 │█▍                                      │ 3.35 ms
rule-020-1 │█▍                                      │ 3.29 ms
rule-011-1 │█▍                                      │ 3.28 ms
rule-048-1 │█▍                                      │ 3.23 ms
rule-075-1 │█▍                                      │ 3.23 ms
rule-063-1 │█▍                                      │ 3.13 ms
rule-007-1 │█▎                                      │ 3.03 ms
…          │                                        │ 68.63 ms in 28 more
```

Total across all containers: **273.5 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **9.0 % busy** (91.0 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 43.33 ms
```

Total across all containers: **43.3 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2700 transactions. Sum of means: **118.7 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
020@1.0.0 │████████████████████████████████████████│ 5.60 ms
021@1.0.0 │██████████████████████████████████████▋ │ 5.42 ms
054@1.0.0 │██████████████████████████████████████▏ │ 5.34 ms
007@1.0.0 │█████████████████████████████████████▌  │ 5.25 ms
048@1.0.0 │████████████████████████████████████▉   │ 5.17 ms
063@1.0.0 │████████████████████████████████████▋   │ 5.13 ms
075@1.0.0 │████████████████████████████████████▌   │ 5.12 ms
074@1.0.0 │████████████████████████████████████    │ 5.05 ms
006@1.0.0 │█████████████████████████████████▉      │ 4.75 ms
018@1.0.0 │███████████████████████████████▊        │ 4.45 ms
010@1.0.0 │████████████████████████████▍           │ 3.98 ms
011@1.0.0 │████████████████████████████▎           │ 3.95 ms
008@1.0.0 │██████████████████████████              │ 3.64 ms
003@1.0.0 │████████████████████████▉               │ 3.49 ms
076@1.0.0 │███████████████████████▌                │ 3.29 ms
…         │                                        │ 49.10 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 020@1.0.0 | 2700 | 5.60 | 9.13 | 274.59 |
| 021@1.0.0 | 2700 | 5.42 | 8.70 | 264.23 |
| 054@1.0.0 | 2700 | 5.34 | 8.39 | 306.20 |
| 007@1.0.0 | 2700 | 5.25 | 9.59 | 315.63 |
| 048@1.0.0 | 2700 | 5.17 | 8.52 | 237.94 |
| 063@1.0.0 | 2700 | 5.13 | 8.64 | 284.82 |
| 075@1.0.0 | 2700 | 5.12 | 8.47 | 202.50 |
| 074@1.0.0 | 2700 | 5.05 | 8.15 | 220.15 |
| 006@1.0.0 | 2700 | 4.75 | 8.06 | 226.81 |
| 018@1.0.0 | 2700 | 4.45 | 7.50 | 242.36 |
| 010@1.0.0 | 2700 | 3.98 | 7.29 | 165.16 |
| 011@1.0.0 | 2700 | 3.95 | 7.65 | 137.13 |
| 008@1.0.0 | 2700 | 3.64 | 6.88 | 217.25 |
| 003@1.0.0 | 2700 | 3.49 | 6.41 | 232.94 |
| 076@1.0.0 | 2700 | 3.29 | 6.37 | 254.86 |
| 004@1.0.0 | 2700 | 3.17 | 6.15 | 173.00 |
| 001@1.0.0 | 2700 | 3.12 | 5.97 | 181.98 |
| 017@1.0.0 | 2700 | 3.04 | 6.06 | 206.67 |
| 044@1.0.0 | 2700 | 3.00 | 6.11 | 210.89 |
| 016@1.0.0 | 2700 | 2.95 | 5.83 | 220.62 |
| 030@1.0.0 | 2700 | 2.95 | 5.75 | 166.65 |
| 028@1.0.0 | 2700 | 2.82 | 6.01 | 218.65 |
| 045@1.0.0 | 2700 | 2.79 | 5.66 | 181.44 |
| 090@1.0.0 | 2700 | 2.74 | 5.74 | 214.44 |
| 027@1.0.0 | 2700 | 2.67 | 5.70 | 238.14 |
| 084@1.0.0 | 2700 | 2.67 | 5.52 | 191.54 |
| 024@1.0.0 | 2700 | 2.64 | 5.32 | 237.15 |
| 026@1.0.0 | 2700 | 2.56 | 5.58 | 186.90 |
| 002@1.0.0 | 2700 | 2.56 | 5.16 | 281.26 |
| 078@1.0.0 | 2700 | 2.50 | 5.71 | 124.57 |
| 083@1.0.0 | 2700 | 2.42 | 5.05 | 166.52 |
| 025@1.0.0 | 2700 | 2.28 | 5.19 | 82.18 |
| EFRuP@1.0.0 | 2700 | 2.07 | 6.04 | 18.04 |
| 091@1.0.0 | 2700 | 0.15 | 0.24 | 2.43 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 18/s | 4.6 | 2.2 | 0.5 | 1.9 | 15.3 |
| 24/s | 6.4 | 2.3 | 0.5 | 2.0 | 23.5 |
| 30/s | 9.1 | 2.7 | 0.6 | 3.8 | 35.2 |

```
TMS dataprep   │██████████▍                             │ 9.10 ms
event-director │███▏                                    │ 2.70 ms
typology-proc  │████▍                                   │ 3.80 ms
TADProc        │████████████████████████████████████████│ 35.20 ms
```

Stages sum to **50.8 ms** against a **90.3 ms** mean round trip — **44 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-06-p99-ceiling`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 18/s | 59.4 ms | 57.9 ms | -3 % · |
| 24/s | 91.8 ms | 69.0 ms | -25 % ✅ |
| 30/s | 187.1 ms | 90.3 ms | -52 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-07-batching/metrics.json`. Raw evidence in `evidence/`.*
