# item-12-choke — find the choking point: 30-48 txn/s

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

Round trip mean **81.4 ms**, completion **100.0 %**, compared against `item-11-pgss` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 33 % | ███░░░░░░░ of 8 cores | 3.4 | | 91.63 |
| 33 rules (busiest: rule-007) | 9 % | █░░░░░░░░░ of 33 cores | — | | 90.45 |
| TADProc | 21 % | ██░░░░░░░░ of 4 cores | 31.4 | | 29.03 |
| event-director | 19 % | ██░░░░░░░░ of 4 cores | 2.5 | | 25.89 |
| PostgreSQL | — |   | — | | 25.21 |
| NATS | 2 % | ░░░░░░░░░░ of 16 cores | — | | 12.79 |
| Valkey | 23 % | ██░░░░░░░░ of 1 core | — | | 8.07 |
| TMS | 11 % | █░░░░░░░░░ of 2 cores | 7.4 | | 7.34 |
| event-flow | 7 % | █░░░░░░░░░ of 1 core | — | | 2.57 |
| postgres | — |   | — | | 0.52 |
| hasura | — |   | — | | 0.49 |

Core host **58 % busy**, run queue **2**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **83.9 messages in / 83.9 out per transaction**, **529.8 KB in / 529.8 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 30/s | 36/s | 42/s | 48/s |
|---|---:|---:|---:|---:|---:|
| typology-proc | 8 cores | 33 % | 37 % | 38 % | 38 % |
| event-director | 4 cores | 19 % | 22 % | 25 % | 27 % |
| TADProc | 4 cores | 21 % | 24 % | 25 % | 26 % |
| Valkey **(single-threaded)** | 1 core | 23 % | 24 % | 25 % | 25 % |
| busiest rule | 1 core | 9 % | 11 % | 14 % | 17 % |
| TMS | 2 cores | 11 % | 13 % | 17 % | 17 % |
| event-flow | 1 core | 7 % | 9 % | 10 % | 11 % |
| NATS | 16 cores | 2 % | 2 % | 3 % | 3 % |
| *core host overall* | 16 cores | 58 % | 66.8 % | 71.3 % | 76 % |

| | 30/s | 36/s | 42/s | 48/s |
|---|---:|---:|---:|---:|
| round trip mean | 81 ms | 261 ms | 1328 ms | 7957 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % |
| SLA | ❌ | ❌ | ❌ | ❌ |

**No rate met the SLA.**

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **0 txn/s** (-26 vs item-11-pgss) |
| Lossless throughput | 48 txn/s |
| Overall completion | 100.0 % (14040/14040) |
| pacs002 rows before run | 531,921 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 30/s | 29.96 | 2700 | 2700 | 100.0 % | **81.4** | 70.3 | 166.3 | 253.3 | ❌ fail |
| 36/s | 35.95 | 3240 | 3240 | 100.0 % | **260.7** | 123.5 | 1202.6 | 1377.2 | ❌ fail |
| 42/s | 41.95 | 3780 | 3780 | 100.0 % | **1327.7** | 517.4 | 3662.1 | 4238.2 | ❌ fail |
| 48/s | 47.94 | 4320 | 4320 | 100.0 % | **7957.3** | 7823.4 | 11997.1 | 12482.2 | ❌ fail |

## Per-service breakdown

Measured at **30 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **58.0 % busy** (42.0 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 91.63 ms
tadp-1     │████████████▋                           │ 29.03 ms
ed-1       │███████████▎                            │ 25.89 ms
nats-1     │█████▋                                  │ 12.79 ms
valkey-1   │███▌                                    │ 8.07 ms
tms-1      │███▎                                    │ 7.34 ms
rule-007-1 │█▍                                      │ 3.08 ms
rule-010-1 │█▍                                      │ 3.01 ms
rule-048-1 │█▎                                      │ 3.00 ms
rule-020-1 │█▎                                      │ 2.96 ms
rule-011-1 │█▎                                      │ 2.95 ms
rule-063-1 │█▎                                      │ 2.89 ms
rule-021-1 │█▎                                      │ 2.84 ms
rule-054-1 │█▎                                      │ 2.83 ms
…          │                                        │ 70.47 ms in 28 more
```

Total across all containers: **268.8 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **5.6 % busy** (94.4 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 25.21 ms
```

Total across all containers: **25.2 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2700 transactions. Sum of means: **88.5 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.21 ms
048@1.0.0 │███████████████████████████████▎        │ 3.29 ms
020@1.0.0 │███████████████████████████████         │ 3.27 ms
021@1.0.0 │██████████████████████████████▋         │ 3.23 ms
006@1.0.0 │████████████████████████████▉           │ 3.04 ms
074@1.0.0 │████████████████████████████▉           │ 3.04 ms
054@1.0.0 │████████████████████████████▊           │ 3.03 ms
063@1.0.0 │████████████████████████████▋           │ 3.01 ms
008@1.0.0 │████████████████████████████▎           │ 2.98 ms
075@1.0.0 │███████████████████████████▋            │ 2.91 ms
011@1.0.0 │███████████████████████████▎            │ 2.87 ms
018@1.0.0 │███████████████████████████▏            │ 2.85 ms
010@1.0.0 │██████████████████████████▊             │ 2.82 ms
003@1.0.0 │██████████████████████████              │ 2.74 ms
076@1.0.0 │█████████████████████████▏              │ 2.65 ms
…         │                                        │ 42.56 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2700 | 4.21 | 8.06 | 128.09 |
| 048@1.0.0 | 2700 | 3.29 | 6.47 | 149.06 |
| 020@1.0.0 | 2700 | 3.27 | 6.83 | 82.47 |
| 021@1.0.0 | 2700 | 3.23 | 7.14 | 128.61 |
| 006@1.0.0 | 2700 | 3.04 | 6.21 | 144.24 |
| 074@1.0.0 | 2700 | 3.04 | 5.99 | 79.71 |
| 054@1.0.0 | 2700 | 3.03 | 6.53 | 141.07 |
| 063@1.0.0 | 2700 | 3.01 | 6.28 | 106.82 |
| 008@1.0.0 | 2700 | 2.98 | 6.08 | 127.07 |
| 075@1.0.0 | 2700 | 2.91 | 5.61 | 118.47 |
| 011@1.0.0 | 2700 | 2.87 | 6.20 | 123.74 |
| 018@1.0.0 | 2700 | 2.85 | 6.07 | 104.73 |
| 010@1.0.0 | 2700 | 2.82 | 5.91 | 94.79 |
| 003@1.0.0 | 2700 | 2.74 | 5.37 | 118.13 |
| 076@1.0.0 | 2700 | 2.65 | 5.58 | 101.16 |
| 090@1.0.0 | 2700 | 2.59 | 5.73 | 133.47 |
| 004@1.0.0 | 2700 | 2.58 | 5.61 | 113.43 |
| 084@1.0.0 | 2700 | 2.51 | 5.21 | 158.41 |
| 028@1.0.0 | 2700 | 2.48 | 5.50 | 122.57 |
| 001@1.0.0 | 2700 | 2.46 | 5.11 | 97.16 |
| 078@1.0.0 | 2700 | 2.40 | 5.39 | 143.61 |
| 044@1.0.0 | 2700 | 2.39 | 5.04 | 144.90 |
| 083@1.0.0 | 2700 | 2.37 | 5.21 | 128.33 |
| 030@1.0.0 | 2700 | 2.37 | 4.90 | 57.34 |
| 026@1.0.0 | 2700 | 2.34 | 5.30 | 62.80 |
| 017@1.0.0 | 2700 | 2.34 | 4.96 | 209.77 |
| 027@1.0.0 | 2700 | 2.33 | 5.26 | 84.41 |
| 016@1.0.0 | 2700 | 2.31 | 5.00 | 119.58 |
| 024@1.0.0 | 2700 | 2.31 | 4.66 | 132.84 |
| 025@1.0.0 | 2700 | 2.30 | 5.04 | 133.50 |
| 045@1.0.0 | 2700 | 2.24 | 4.86 | 65.19 |
| 002@1.0.0 | 2700 | 2.13 | 4.76 | 139.17 |
| EFRuP@1.0.0 | 2700 | 1.94 | 5.20 | 41.35 |
| 091@1.0.0 | 2700 | 0.18 | 0.23 | 32.70 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 30/s | 7.4 | 2.5 | 0.5 | 3.4 | 31.4 |
| 36/s | 11.6 | 2.6 | 0.9 | 17.9 | 55.1 |
| 42/s | 14.0 | 3.1 | 3.3 | 29.4 | 78.0 |
| 48/s | 16.8 | 3.1 | 7.0 | 34.7 | 94.4 |

```
TMS dataprep   │█████████▍                              │ 7.40 ms
event-director │███▏                                    │ 2.50 ms
typology-proc  │████▍                                   │ 3.40 ms
TADProc        │████████████████████████████████████████│ 31.40 ms
```

Stages sum to **44.7 ms** against a **81.4 ms** mean round trip — **45 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-11-pgss`

No overlapping rate stages, so no like-for-like latency comparison is possible.

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-12-choke/metrics.json`. Raw evidence in `evidence/`.*
