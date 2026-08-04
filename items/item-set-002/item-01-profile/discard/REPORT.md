# discard — cold discard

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

## Per-service milliseconds @ 12 txn/s

Round trip mean **65.2 ms**, completion **100.0 %**.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 19 % | ██░░░░░░░░ of 8 cores | 2.4 | | 144.33 |
| 33 rules (busiest: rule-017) | 4 % | ░░░░░░░░░░ of 33 cores | — | | 100.85 |
| TADProc | 14 % | █░░░░░░░░░ of 4 cores | 5.8 | | 55.13 |
| event-director | 8 % | █░░░░░░░░░ of 4 cores | 2.6 | | 29.95 |
| PostgreSQL | — |   | — | | 22.79 |
| Valkey | 21 % | ██░░░░░░░░ of 1 core | — | | 20.02 |
| NATS | 19 % | ██░░░░░░░░ of 1 core | — | | 18.53 |
| TMS | 6 % | █░░░░░░░░░ of 2 cores | 4.0 | | 11.67 |
| event-flow | 3 % | ░░░░░░░░░░ of 1 core | — | | 2.73 |
| postgres | — |   | — | | 1.49 |
| hasura | — |   | — | | 1.30 |
| pgadmin | — |   | — | | 0.06 |

Core host **31.1 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 12/s |
|---|---:|---:|
| Valkey **(single-threaded)** | 1 core | 21 % |
| NATS **(single-threaded)** | 1 core | 19 % |
| typology-proc | 8 cores | 19 % |
| TADProc | 4 cores | 14 % |
| event-director | 4 cores | 8 % |
| TMS | 2 cores | 6 % |
| busiest rule | 1 core | 4 % |
| event-flow | 1 core | 3 % |
| *core host overall* | 16 cores | 31.1 % |

| | 12/s |
|---|---:|
| round trip mean | 65 ms |
| completion | 100.0 % |
| SLA | ❌ |

**No rate met the SLA.**

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **0 txn/s** |
| Lossless throughput | 12 txn/s |
| Overall completion | 100.0 % (360/360) |
| pacs002 rows before run | 480,139 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 12/s | 11.97 | 360 | 360 | 100.0 % | **65.2** | 61.6 | 94.9 | 119.3 | ❌ fail |

## Per-service breakdown

Measured at **12 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **31.1 % busy** (68.9 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 144.33 ms
tadp-1     │███████████████▎                        │ 55.13 ms
ed-1       │████████▎                               │ 29.95 ms
valkey-1   │█████▌                                  │ 20.02 ms
nats-1     │█████▏                                  │ 18.53 ms
tms-1      │███▎                                    │ 11.67 ms
rule-017-1 │█▏                                      │ 4.04 ms
rule-002-1 │█                                       │ 3.74 ms
rule-016-1 │█                                       │ 3.72 ms
rule-024-1 │█                                       │ 3.63 ms
rule-025-1 │█                                       │ 3.53 ms
rule-007-1 │▉                                       │ 3.37 ms
rule-054-1 │▉                                       │ 3.29 ms
rule-027-1 │▉                                       │ 3.14 ms
…          │                                        │ 77.97 ms in 29 more
```

Total across all containers: **386.1 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **2.2 % busy** (97.8 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 22.79 ms
```

Total across all containers: **22.8 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 360 transactions. Sum of means: **75.8 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.07 ms
025@1.0.0 │█████████████████████████▍              │ 2.58 ms
008@1.0.0 │████████████████████████▋               │ 2.50 ms
017@1.0.0 │████████████████████████▋               │ 2.50 ms
054@1.0.0 │████████████████████████▎               │ 2.46 ms
004@1.0.0 │████████████████████████▏               │ 2.46 ms
074@1.0.0 │████████████████████████                │ 2.44 ms
083@1.0.0 │███████████████████████▉                │ 2.43 ms
003@1.0.0 │███████████████████████▉                │ 2.42 ms
024@1.0.0 │███████████████████████▉                │ 2.42 ms
030@1.0.0 │███████████████████████▍                │ 2.38 ms
002@1.0.0 │███████████████████████▎                │ 2.37 ms
063@1.0.0 │███████████████████████▎                │ 2.36 ms
016@1.0.0 │██████████████████████▌                 │ 2.29 ms
075@1.0.0 │██████████████████████▍                 │ 2.28 ms
…         │                                        │ 37.84 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 360 | 4.07 | 6.40 | 104.86 |
| 025@1.0.0 | 360 | 2.58 | 3.30 | 57.21 |
| 008@1.0.0 | 360 | 2.50 | 3.97 | 28.50 |
| 017@1.0.0 | 360 | 2.50 | 3.00 | 60.80 |
| 054@1.0.0 | 360 | 2.46 | 4.20 | 75.14 |
| 004@1.0.0 | 360 | 2.46 | 3.96 | 63.33 |
| 074@1.0.0 | 360 | 2.44 | 3.96 | 45.42 |
| 083@1.0.0 | 360 | 2.43 | 4.66 | 60.56 |
| 003@1.0.0 | 360 | 2.42 | 4.21 | 56.36 |
| 024@1.0.0 | 360 | 2.42 | 3.59 | 33.14 |
| 030@1.0.0 | 360 | 2.38 | 4.68 | 61.07 |
| 002@1.0.0 | 360 | 2.37 | 3.08 | 67.51 |
| 063@1.0.0 | 360 | 2.36 | 3.54 | 65.45 |
| 016@1.0.0 | 360 | 2.29 | 3.15 | 35.36 |
| 075@1.0.0 | 360 | 2.28 | 3.90 | 67.72 |
| 001@1.0.0 | 360 | 2.28 | 3.72 | 50.04 |
| 044@1.0.0 | 360 | 2.22 | 3.88 | 52.22 |
| 006@1.0.0 | 360 | 2.22 | 3.90 | 43.85 |
| 076@1.0.0 | 360 | 2.21 | 3.46 | 57.17 |
| 090@1.0.0 | 360 | 2.20 | 3.62 | 61.93 |
| 026@1.0.0 | 360 | 2.20 | 3.63 | 37.15 |
| 010@1.0.0 | 360 | 2.20 | 3.58 | 55.04 |
| 018@1.0.0 | 360 | 2.16 | 3.57 | 54.31 |
| 021@1.0.0 | 360 | 2.12 | 3.58 | 44.43 |
| 020@1.0.0 | 360 | 2.12 | 3.65 | 36.99 |
| 048@1.0.0 | 360 | 2.10 | 3.33 | 49.08 |
| 078@1.0.0 | 360 | 2.04 | 3.31 | 47.88 |
| 028@1.0.0 | 360 | 2.03 | 4.32 | 26.45 |
| 011@1.0.0 | 360 | 2.03 | 3.39 | 48.15 |
| 045@1.0.0 | 360 | 2.01 | 3.48 | 46.66 |
| 084@1.0.0 | 360 | 1.98 | 3.02 | 66.01 |
| 027@1.0.0 | 360 | 1.88 | 3.25 | 39.45 |
| EFRuP@1.0.0 | 360 | 1.70 | 4.53 | 11.58 |
| 091@1.0.0 | 360 | 0.16 | 0.23 | 0.55 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 12/s | 4.0 | 2.6 | 0.7 | 2.4 | 5.8 |

```
TMS dataprep   │███████████████████████████▋            │ 4.00 ms
event-director │█████████████████▉                      │ 2.60 ms
typology-proc  │████████████████▌                       │ 2.40 ms
TADProc        │████████████████████████████████████████│ 5.80 ms
```

Stages sum to **14.8 ms** against a **65.2 ms** mean round trip — **77 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

> ⚠ Above ~70 % unattributed with nothing saturated, the cost is usually in-process work no stage timer covers. That signature is how the APM agent was found.

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-01-profile/discard/metrics.json`. Raw evidence in `evidence/`.*
