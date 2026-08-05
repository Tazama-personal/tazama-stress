# item-11-pgss — query attribution at 26 txn/s

### CPU per service, per transaction

![CPU per service, per transaction](charts/services.png)

### Memory per service (current vs peak)

![Memory per service (current vs peak)](charts/memory.png)

### Per-rule processing time

![Per-rule processing time](charts/rules.png)

### Pipeline stages (p95)

![Pipeline stages (p95)](charts/stages.png)

## Per-service milliseconds @ 26 txn/s

Round trip mean **62.2 ms**, completion **100.0 %**, compared against `item-10-max-tps` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 28 % | ███░░░░░░░ of 8 cores | 1.7 | -6% | 90.97 -5% |
| 33 rules (busiest: rule-007) | 8 % | █░░░░░░░░░ of 33 cores | — | | 88.26 · |
| TADProc | 18 % | ██░░░░░░░░ of 4 cores | 20.9 | -11% | 28.55 -4% |
| PostgreSQL | — |   | — | | 27.02 +8% |
| event-director | 16 % | ██░░░░░░░░ of 4 cores | 2.3 | · | 25.11 -2% |
| NATS | 2 % | ░░░░░░░░░░ of 16 cores | — | | 13.28 -3% |
| Valkey | 21 % | ██░░░░░░░░ of 1 core | — | | 8.51 -3% |
| TMS | 11 % | █░░░░░░░░░ of 2 cores | 5.4 | -18% | 8.51 +11% |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.55 -3% |
| postgres | — |   | — | | 0.57 · |
| hasura | — |   | — | | 0.55 -7% |

Core host **50.6 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **84.6 messages in / 84.6 out per transaction**, **531 KB in / 531 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 26/s |
|---|---:|---:|
| typology-proc | 8 cores | 28 % |
| Valkey **(single-threaded)** | 1 core | 21 % |
| TADProc | 4 cores | 18 % |
| event-director | 4 cores | 16 % |
| TMS | 2 cores | 11 % |
| busiest rule | 1 core | 8 % |
| event-flow | 1 core | 6 % |
| NATS | 16 cores | 2 % |
| *core host overall* | 16 cores | 50.6 % |

| | 26/s |
|---|---:|
| round trip mean | 62 ms |
| completion | 100.0 % |
| SLA | ✅ |

**Breaking point: above 26 txn/s.** At that rate the most loaded service is **typology-proc at 28 % of its assigned CPU**.

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **26 txn/s** (+0 vs item-10-max-tps) |
| Lossless throughput | 26 txn/s |
| Overall completion | 100.0 % (2340/2340) |
| pacs002 rows before run | 529,461 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 26/s | 26.00 | 2340 | 2340 | 100.0 % | **62.2** | 54.0 | 106.0 | 178.2 | ✅ pass |

## Per-service breakdown

Measured at **26 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **50.6 % busy** (49.4 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 90.97 ms
tadp-1     │████████████▌                           │ 28.55 ms
ed-1       │███████████                             │ 25.11 ms
nats-1     │█████▉                                  │ 13.28 ms
valkey-1   │███▊                                    │ 8.51 ms
tms-1      │███▊                                    │ 8.51 ms
rule-007-1 │█▍                                      │ 3.05 ms
rule-011-1 │█▎                                      │ 2.88 ms
rule-020-1 │█▎                                      │ 2.89 ms
rule-010-1 │█▎                                      │ 2.85 ms
rule-048-1 │█▎                                      │ 2.84 ms
rule-021-1 │█▎                                      │ 2.81 ms
rule-054-1 │█▎                                      │ 2.78 ms
rule-075-1 │█▎                                      │ 2.77 ms
…          │                                        │ 69.06 ms in 28 more
```

Total across all containers: **266.9 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **5.5 % busy** (94.5 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 27.02 ms
```

Total across all containers: **27.0 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2340 transactions. Sum of means: **83.4 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.10 ms
020@1.0.0 │███████████████████████████████▎        │ 3.20 ms
074@1.0.0 │██████████████████████████████▏         │ 3.09 ms
021@1.0.0 │██████████████████████████████          │ 3.08 ms
048@1.0.0 │█████████████████████████████▏          │ 2.98 ms
006@1.0.0 │████████████████████████████▉           │ 2.96 ms
075@1.0.0 │████████████████████████████▎           │ 2.90 ms
008@1.0.0 │████████████████████████████▎           │ 2.89 ms
018@1.0.0 │███████████████████████████▌            │ 2.81 ms
063@1.0.0 │███████████████████████████▌            │ 2.81 ms
054@1.0.0 │███████████████████████████▏            │ 2.78 ms
003@1.0.0 │██████████████████████████              │ 2.67 ms
011@1.0.0 │█████████████████████████▊              │ 2.64 ms
004@1.0.0 │█████████████████████████▎              │ 2.59 ms
010@1.0.0 │████████████████████████▉               │ 2.55 ms
…         │                                        │ 39.35 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2340 | 4.10 | 7.49 | 175.85 |
| 020@1.0.0 | 2340 | 3.20 | 6.14 | 93.31 |
| 074@1.0.0 | 2340 | 3.09 | 5.58 | 106.24 |
| 021@1.0.0 | 2340 | 3.08 | 6.13 | 132.47 |
| 048@1.0.0 | 2340 | 2.98 | 5.42 | 112.93 |
| 006@1.0.0 | 2340 | 2.96 | 5.24 | 112.06 |
| 075@1.0.0 | 2340 | 2.90 | 5.04 | 137.81 |
| 008@1.0.0 | 2340 | 2.89 | 5.53 | 81.86 |
| 018@1.0.0 | 2340 | 2.81 | 5.33 | 123.21 |
| 063@1.0.0 | 2340 | 2.81 | 4.83 | 143.49 |
| 054@1.0.0 | 2340 | 2.78 | 5.14 | 125.27 |
| 003@1.0.0 | 2340 | 2.67 | 4.95 | 113.59 |
| 011@1.0.0 | 2340 | 2.64 | 5.25 | 60.00 |
| 004@1.0.0 | 2340 | 2.59 | 4.75 | 112.75 |
| 010@1.0.0 | 2340 | 2.55 | 4.83 | 90.38 |
| 030@1.0.0 | 2340 | 2.46 | 4.62 | 127.15 |
| 076@1.0.0 | 2340 | 2.46 | 4.84 | 127.13 |
| 001@1.0.0 | 2340 | 2.41 | 4.43 | 111.58 |
| 028@1.0.0 | 2340 | 2.40 | 4.93 | 110.50 |
| 044@1.0.0 | 2340 | 2.38 | 4.45 | 107.92 |
| 078@1.0.0 | 2340 | 2.26 | 4.59 | 78.99 |
| 045@1.0.0 | 2340 | 2.25 | 4.24 | 113.68 |
| 026@1.0.0 | 2340 | 2.20 | 4.27 | 108.72 |
| 083@1.0.0 | 2340 | 2.13 | 4.10 | 140.01 |
| 090@1.0.0 | 2340 | 2.13 | 4.27 | 86.40 |
| 016@1.0.0 | 2340 | 2.12 | 3.81 | 121.99 |
| 084@1.0.0 | 2340 | 2.12 | 4.48 | 81.04 |
| 017@1.0.0 | 2340 | 2.10 | 3.77 | 120.04 |
| 024@1.0.0 | 2340 | 2.06 | 3.71 | 112.79 |
| 027@1.0.0 | 2340 | 2.06 | 4.20 | 83.25 |
| 025@1.0.0 | 2340 | 2.00 | 3.48 | 134.87 |
| 002@1.0.0 | 2340 | 1.99 | 3.55 | 136.05 |
| EFRuP@1.0.0 | 2340 | 1.63 | 4.31 | 38.17 |
| 091@1.0.0 | 2340 | 0.18 | 0.23 | 42.73 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 26/s | 5.4 | 2.3 | 0.5 | 1.7 | 20.9 |

```
TMS dataprep   │██████████▍                             │ 5.40 ms
event-director │████▍                                   │ 2.30 ms
typology-proc  │███▎                                    │ 1.70 ms
TADProc        │████████████████████████████████████████│ 20.90 ms
```

Stages sum to **30.3 ms** against a **62.2 ms** mean round trip — **51 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-10-max-tps`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 26/s | 65.7 ms | 62.2 ms | -5 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-11-pgss/metrics.json`. Raw evidence in `evidence/`.*
