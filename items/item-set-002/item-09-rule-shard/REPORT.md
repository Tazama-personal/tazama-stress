# item-09-rule-shard — 2nd rule shard on .34 (pool bound now fixes item-16's cause)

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

## Per-service milliseconds @ 24 txn/s

Round trip mean **70.7 ms**, completion **100.0 %**, compared against `item-08-confirm24` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 29 % | ███░░░░░░░ of 8 cores | 2.1 | +24% | 101.28 +4% |
| 33 rules (busiest: rule-007) | 4 % | ░░░░░░░░░░ of 33 cores | — | | 50.27 |
| PostgreSQL | — |   | — | | 35.76 +53% |
| TADProc | 19 % | ██░░░░░░░░ of 4 cores | 24.0 | +16% | 33.58 +9% |
| event-director | 15 % | ██░░░░░░░░ of 4 cores | 2.8 | +22% | 27.22 +4% |
| NATS | 36 % | ████░░░░░░ of 1 core | — | | 15.95 +13% |
| Valkey | 22 % | ██░░░░░░░░ of 1 core | — | | 9.81 +4% |
| TMS | 9 % | █░░░░░░░░░ of 2 cores | 7.2 | +26% | 7.80 -9% |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.82 +11% |
| shard-rule-007 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.71 |
| shard-rule-048 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.67 |
| shard-rule-011 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.67 |
| shard-rule-020 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.67 |
| shard-rule-076 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.66 |
| shard-rule-054 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.65 |
| shard-rule-010 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.64 |
| shard-rule-003 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.63 |
| shard-rule-004 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.63 |
| shard-rule-025 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.62 |
| shard-rule-090 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.62 |
| shard-rule-021 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.62 |
| shard-rule-063 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.61 |
| shard-rule-074 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.60 |
| shard-rule-026 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.59 |
| shard-rule-027 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.59 |
| shard-rule-024 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.59 |
| shard-rule-006 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.58 |
| shard-rule-083 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.57 |
| shard-rule-001 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.57 |
| shard-rule-008 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.56 |
| shard-rule-075 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.56 |
| shard-rule-078 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.56 |
| shard-rule-002 | 4 % | ░░░░░░░░░░ of 1 core | — | | 1.55 |
| shard-rule-017 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.54 |
| shard-rule-044 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.54 |
| shard-rule-030 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.53 |
| shard-rule-018 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.53 |
| shard-rule-016 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.53 |
| shard-rule-084 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.52 |
| shard-rule-028 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.51 |
| shard-rule-045 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.50 |
| shard-rule-091 | 3 % | ░░░░░░░░░░ of 1 core | — | | 1.25 |
| postgres | — |   | — | | 0.67 -6% |
| hasura | — |   | — | | 0.65 +5% |

Core host **44.6 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **84.6 messages in / 84.6 out per transaction**, **531 KB in / 531 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 24/s | 30/s | 36/s |
|---|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 36 % | 40 % | 44 % |
| typology-proc | 8 cores | 29 % | 32 % | 38 % |
| Valkey **(single-threaded)** | 1 core | 22 % | 23 % | 25 % |
| TADProc | 4 cores | 19 % | 20 % | 25 % |
| event-director | 4 cores | 15 % | 17 % | 22 % |
| TMS | 2 cores | 9 % | 14 % | 14 % |
| event-flow | 1 core | 6 % | 7 % | 9 % |
| busiest rule | 1 core | 4 % | 5 % | 6 % |
| *core host overall* | 16 cores | 44.6 % | 49.8 % | 57.9 % |

| | 24/s | 30/s | 36/s |
|---|---:|---:|---:|
| round trip mean | 71 ms | 92 ms | 136 ms |
| completion | 100.0 % | 100.0 % | 100.0 % |
| SLA | ❌ | ❌ | ❌ |

**No rate met the SLA.**

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **0 txn/s** (-24 vs item-08-confirm24) |
| Lossless throughput | 36 txn/s |
| Overall completion | 100.0 % (8100/8100) |
| pacs002 rows before run | 514,941 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 24.00 | 2160 | 2160 | 100.0 % | **70.7** | 60.5 | 125.0 | 205.7 | ❌ fail |
| 30/s | 30.00 | 2700 | 2700 | 100.0 % | **92.4** | 60.0 | 165.4 | 1191.9 | ❌ fail |
| 36/s | 35.92 | 3240 | 3240 | 100.0 % | **135.5** | 79.9 | 528.1 | 1011.0 | ❌ fail |

## Per-service breakdown

Measured at **36 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **57.9 % busy** (42.1 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 88.41 ms
tadp-1     │█████████████▎                          │ 29.17 ms
ed-1       │███████████▋                            │ 25.80 ms
nats-1     │█████▉                                  │ 12.87 ms
tms-1      │███▊                                    │ 8.16 ms
valkey-1   │███▍                                    │ 7.38 ms
ef-1       │█▏                                      │ 2.53 ms
rule-010-1 │▊                                       │ 1.79 ms
rule-048-1 │▊                                       │ 1.78 ms
rule-011-1 │▊                                       │ 1.78 ms
rule-020-1 │▊                                       │ 1.73 ms
rule-063-1 │▊                                       │ 1.70 ms
rule-075-1 │▊                                       │ 1.68 ms
rule-021-1 │▊                                       │ 1.65 ms
…          │                                        │ 36.62 ms in 28 more
```

Total across all containers: **223.1 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **25.9 % busy** (74.1 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 61.54 ms
shard-rule-054-1 │▊                                       │ 1.24 ms
shard-rule-063-1 │▊                                       │ 1.16 ms
shard-rule-048-1 │▊                                       │ 1.14 ms
shard-rule-020-1 │▊                                       │ 1.14 ms
shard-rule-075-1 │▊                                       │ 1.13 ms
shard-rule-010-1 │▊                                       │ 1.12 ms
shard-rule-011-1 │▊                                       │ 1.10 ms
shard-rule-007-1 │▊                                       │ 1.09 ms
shard-rule-021-1 │▊                                       │ 1.07 ms
shard-rule-025-1 │▋                                       │ 1.05 ms
shard-rule-026-1 │▋                                       │ 1.05 ms
shard-rule-006-1 │▋                                       │ 1.04 ms
shard-rule-018-1 │▋                                       │ 1.04 ms
…                │                                        │ 19.70 ms in 20 more
```

Total across all containers: **95.6 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 3240 transactions. Sum of means: **180 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 11.54 ms
074@1.0.0 │███████████████████████████████▏        │ 9.00 ms
021@1.0.0 │██████████████████████████████▊         │ 8.86 ms
048@1.0.0 │██████████████████████████████▊         │ 8.86 ms
063@1.0.0 │█████████████████████████████▊          │ 8.59 ms
020@1.0.0 │████████████████████████████▍           │ 8.17 ms
006@1.0.0 │███████████████████████████▋            │ 7.96 ms
011@1.0.0 │█████████████████████████▎              │ 7.30 ms
018@1.0.0 │████████████████████████▊               │ 7.15 ms
075@1.0.0 │██████████████████████▌                 │ 6.48 ms
054@1.0.0 │█████████████████████▋                  │ 6.23 ms
078@1.0.0 │██████████████████▋                     │ 5.38 ms
004@1.0.0 │█████████████████▉                      │ 5.16 ms
027@1.0.0 │█████████████████▋                      │ 5.09 ms
001@1.0.0 │█████████████████▌                      │ 5.06 ms
…         │                                        │ 69.21 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 3240 | 11.54 | 11.31 | 1222.88 |
| 074@1.0.0 | 3240 | 9.00 | 10.56 | 1000.26 |
| 021@1.0.0 | 3240 | 8.86 | 12.49 | 886.44 |
| 048@1.0.0 | 3240 | 8.86 | 11.74 | 973.17 |
| 063@1.0.0 | 3240 | 8.59 | 10.83 | 1028.23 |
| 020@1.0.0 | 3240 | 8.17 | 12.24 | 997.41 |
| 006@1.0.0 | 3240 | 7.96 | 11.13 | 949.41 |
| 011@1.0.0 | 3240 | 7.30 | 8.85 | 1035.55 |
| 018@1.0.0 | 3240 | 7.15 | 11.40 | 988.08 |
| 075@1.0.0 | 3240 | 6.48 | 9.85 | 957.71 |
| 054@1.0.0 | 3240 | 6.23 | 10.63 | 543.98 |
| 078@1.0.0 | 3240 | 5.38 | 7.20 | 938.85 |
| 004@1.0.0 | 3240 | 5.16 | 8.29 | 856.63 |
| 027@1.0.0 | 3240 | 5.09 | 6.67 | 937.40 |
| 001@1.0.0 | 3240 | 5.06 | 7.59 | 957.50 |
| 003@1.0.0 | 3240 | 5.00 | 8.45 | 807.82 |
| 010@1.0.0 | 3240 | 4.69 | 8.66 | 995.56 |
| 008@1.0.0 | 3240 | 4.63 | 7.93 | 935.91 |
| 084@1.0.0 | 3240 | 4.51 | 6.29 | 784.00 |
| 044@1.0.0 | 3240 | 4.47 | 6.76 | 900.80 |
| 045@1.0.0 | 3240 | 4.44 | 7.02 | 918.55 |
| 030@1.0.0 | 3240 | 4.44 | 6.72 | 949.26 |
| 083@1.0.0 | 3240 | 3.86 | 6.26 | 789.96 |
| 090@1.0.0 | 3240 | 3.77 | 6.94 | 647.62 |
| 017@1.0.0 | 3240 | 3.71 | 7.03 | 827.40 |
| 016@1.0.0 | 3240 | 3.63 | 6.60 | 591.48 |
| 076@1.0.0 | 3240 | 3.62 | 7.37 | 417.74 |
| 026@1.0.0 | 3240 | 3.49 | 6.66 | 547.02 |
| 028@1.0.0 | 3240 | 3.34 | 6.42 | 688.70 |
| 025@1.0.0 | 3240 | 3.33 | 6.34 | 874.44 |
| 024@1.0.0 | 3240 | 3.26 | 5.87 | 659.59 |
| 002@1.0.0 | 3240 | 3.01 | 5.52 | 586.91 |
| EFRuP@1.0.0 | 3240 | 1.87 | 5.62 | 31.85 |
| 091@1.0.0 | 3240 | 0.14 | 0.22 | 3.77 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 7.2 | 2.8 | 0.5 | 2.1 | 24.0 |
| 30/s | 8.9 | 2.3 | 0.5 | 2.4 | 26.2 |
| 36/s | 10.0 | 2.3 | 0.6 | 9.4 | 39.8 |

```
TMS dataprep   │██████████                              │ 10.00 ms
event-director │██▎                                     │ 2.30 ms
typology-proc  │█████████▌                              │ 9.40 ms
TADProc        │████████████████████████████████████████│ 39.80 ms
```

Stages sum to **61.5 ms** against a **135.5 ms** mean round trip — **55 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-08-confirm24`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 24/s | 62.9 ms | 70.7 ms | +12 % ❌ |
| 30/s | 77.3 ms | 92.4 ms | +20 % ❌ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-09-rule-shard/metrics.json`. Raw evidence in `evidence/`.*
