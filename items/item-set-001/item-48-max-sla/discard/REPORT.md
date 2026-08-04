# discard — cold discard

### CPU per service, per transaction

![CPU per service, per transaction](charts/services.png)

### Per-rule processing time

![Per-rule processing time](charts/rules.png)

### Pipeline stages (p95)

![Pipeline stages (p95)](charts/stages.png)

## Per-service milliseconds @ 12 txn/s

Round trip mean **77.5 ms**, completion **100.0 %**.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 23 % | ██░░░░░░░░ of 8 cores | 3.9 | | 174.56 |
| 33 rules (busiest: rule-007) | 4 % | ░░░░░░░░░░ of 33 cores | — | | 95.15 |
| TADProc | 17 % | ██░░░░░░░░ of 4 cores | 7.2 | | 63.06 |
| event-director | 8 % | █░░░░░░░░░ of 4 cores | 3.1 | | 31.26 |
| PostgreSQL | — |   | — | | 23.29 |
| Valkey | 22 % | ██░░░░░░░░ of 1 core | — | | 20.85 |
| NATS | 20 % | ██░░░░░░░░ of 1 core | — | | 18.49 |
| TMS | 7 % | █░░░░░░░░░ of 2 cores | 4.5 | | 12.85 |
| event-flow | 3 % | ░░░░░░░░░░ of 1 core | — | | 2.79 |
| hasura | — |   | — | | 1.28 |
| postgres | — |   | — | | 1.24 |
| pgadmin | — |   | — | | 0.05 |

Core host **34.7 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 12/s |
|---|---:|---:|
| typology-proc | 8 cores | 23 % |
| Valkey **(single-threaded)** | 1 core | 22 % |
| NATS **(single-threaded)** | 1 core | 20 % |
| TADProc | 4 cores | 17 % |
| event-director | 4 cores | 8 % |
| TMS | 2 cores | 7 % |
| busiest rule | 1 core | 4 % |
| event-flow | 1 core | 3 % |
| *core host overall* | 16 cores | 34.7 % |

| | 12/s |
|---|---:|
| round trip mean | 78 ms |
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
| pacs002 rows before run | 476,819 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 12/s | 11.97 | 360 | 360 | 100.0 % | **77.5** | 69.8 | 125.7 | 277.6 | ❌ fail |

## Per-service breakdown

Measured at **12 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **34.7 % busy** (65.3 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 174.56 ms
tadp-1     │██████████████▌                         │ 63.06 ms
ed-1       │███████▏                                │ 31.26 ms
valkey-1   │████▊                                   │ 20.85 ms
nats-1     │████▎                                   │ 18.49 ms
tms-1      │███                                     │ 12.85 ms
rule-007-1 │▊                                       │ 3.41 ms
rule-084-1 │▊                                       │ 3.02 ms
rule-045-1 │▋                                       │ 2.99 ms
rule-074-1 │▋                                       │ 2.97 ms
rule-020-1 │▋                                       │ 2.96 ms
rule-048-1 │▋                                       │ 2.96 ms
rule-010-1 │▋                                       │ 2.94 ms
rule-024-1 │▋                                       │ 2.93 ms
…          │                                        │ 76.28 ms in 28 more
```

Total across all containers: **421.6 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **2.3 % busy** (97.7 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 23.29 ms
```

Total across all containers: **23.3 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 360 transactions. Sum of means: **83.6 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 5.53 ms
025@1.0.0 │████████████████████████▊               │ 3.42 ms
024@1.0.0 │█████████████████████▊                  │ 3.00 ms
074@1.0.0 │█████████████████████                   │ 2.89 ms
026@1.0.0 │████████████████████▉                   │ 2.89 ms
002@1.0.0 │████████████████████                    │ 2.76 ms
008@1.0.0 │███████████████████▋                    │ 2.71 ms
003@1.0.0 │███████████████████▏                    │ 2.64 ms
017@1.0.0 │███████████████████▏                    │ 2.64 ms
001@1.0.0 │██████████████████▌                     │ 2.56 ms
006@1.0.0 │██████████████████▍                     │ 2.54 ms
048@1.0.0 │██████████████████▏                     │ 2.51 ms
004@1.0.0 │█████████████████▉                      │ 2.47 ms
021@1.0.0 │█████████████████▊                      │ 2.45 ms
044@1.0.0 │█████████████████▌                      │ 2.42 ms
…         │                                        │ 40.20 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 360 | 5.53 | 7.74 | 210.44 |
| 025@1.0.0 | 360 | 3.42 | 3.64 | 208.23 |
| 024@1.0.0 | 360 | 3.00 | 3.63 | 206.94 |
| 074@1.0.0 | 360 | 2.89 | 6.08 | 54.63 |
| 026@1.0.0 | 360 | 2.89 | 3.96 | 210.76 |
| 002@1.0.0 | 360 | 2.76 | 3.55 | 207.38 |
| 008@1.0.0 | 360 | 2.71 | 5.08 | 63.17 |
| 003@1.0.0 | 360 | 2.64 | 5.58 | 47.38 |
| 017@1.0.0 | 360 | 2.64 | 3.31 | 207.58 |
| 001@1.0.0 | 360 | 2.56 | 6.04 | 55.13 |
| 006@1.0.0 | 360 | 2.54 | 5.12 | 61.58 |
| 048@1.0.0 | 360 | 2.51 | 4.54 | 66.67 |
| 004@1.0.0 | 360 | 2.47 | 4.47 | 45.96 |
| 021@1.0.0 | 360 | 2.45 | 4.53 | 45.81 |
| 044@1.0.0 | 360 | 2.42 | 4.42 | 54.23 |
| 020@1.0.0 | 360 | 2.40 | 4.33 | 55.48 |
| 028@1.0.0 | 360 | 2.38 | 4.60 | 59.44 |
| 030@1.0.0 | 360 | 2.37 | 4.67 | 44.23 |
| 018@1.0.0 | 360 | 2.37 | 4.50 | 62.84 |
| 075@1.0.0 | 360 | 2.33 | 4.71 | 42.65 |
| 063@1.0.0 | 360 | 2.31 | 3.73 | 81.21 |
| 045@1.0.0 | 360 | 2.25 | 4.21 | 34.38 |
| 084@1.0.0 | 360 | 2.23 | 4.34 | 61.42 |
| 054@1.0.0 | 360 | 2.21 | 3.65 | 50.54 |
| 011@1.0.0 | 360 | 2.19 | 3.97 | 57.89 |
| 078@1.0.0 | 360 | 2.19 | 4.08 | 64.12 |
| 090@1.0.0 | 360 | 2.19 | 4.08 | 69.18 |
| 076@1.0.0 | 360 | 2.15 | 3.91 | 49.90 |
| 010@1.0.0 | 360 | 2.15 | 3.85 | 73.18 |
| 027@1.0.0 | 360 | 2.12 | 3.58 | 58.54 |
| 016@1.0.0 | 360 | 2.10 | 3.29 | 53.80 |
| 083@1.0.0 | 360 | 2.09 | 3.83 | 64.08 |
| EFRuP@1.0.0 | 360 | 2.03 | 5.87 | 14.27 |
| 091@1.0.0 | 360 | 0.15 | 0.21 | 0.74 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 12/s | 4.5 | 3.1 | 0.8 | 3.9 | 7.2 |

```
TMS dataprep   │█████████████████████████               │ 4.50 ms
event-director │█████████████████▎                      │ 3.10 ms
typology-proc  │█████████████████████▋                  │ 3.90 ms
TADProc        │████████████████████████████████████████│ 7.20 ms
```

Stages sum to **18.7 ms** against a **77.5 ms** mean round trip — **76 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

> ⚠ Above ~70 % unattributed with nothing saturated, the cost is usually in-process work no stage timer covers. That signature is how the APM agent was found.

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-48-max-sla/discard/metrics.json`. Raw evidence in `evidence/`.*
