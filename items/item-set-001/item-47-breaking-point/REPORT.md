# item-47-breaking-point — find the breaking point: 24-48 txn/s

### Latency vs arrival rate

![Latency vs arrival rate](charts/latency.png)

### CPU per service, per transaction

![CPU per service, per transaction](charts/services.png)

### Per-rule processing time

![Per-rule processing time](charts/rules.png)

### Pipeline stages (p95)

![Pipeline stages (p95)](charts/stages.png)

## Per-service milliseconds @ 24 txn/s

Round trip mean **105.1 ms**, completion **100.0 %**, compared against `item-46-tms-response` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 33 % | ███░░░░░░░ of 8 cores | 7.8 | +81% | 118.19 +7% |
| 33 rules (busiest: rule-007) | 7 % | █░░░░░░░░░ of 33 cores | — | | 88.44 +3% |
| TADProc | 31 % | ███░░░░░░░ of 4 cores | 18.7 | +22% | 54.78 +7% |
| event-director | 15 % | █░░░░░░░░░ of 4 cores | 2.4 | +4% | 26.16 · |
| PostgreSQL | — |   | — | | 22.36 · |
| NATS | 36 % | ████░░░░░░ of 1 core | — | | 16.04 +5% |
| Valkey | 25 % | ███░░░░░░░ of 1 core | — | | 11.27 · |
| TMS | 12 % | █░░░░░░░░░ of 2 cores | 7.7 | +5% | 11.13 +8% |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.53 +2% |
| postgres | — |   | — | | 0.64 · |
| hasura | — |   | — | | 0.64 +23% |

Core host **55.7 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 24/s | 30/s | 36/s | 42/s | 48/s |
|---|---:|---:|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 36 % | 38 % | 40 % | 41 % | 40 % |
| typology-proc | 8 cores | 33 % | 36 % | 39 % | 39 % | 40 % |
| TADProc | 4 cores | 31 % | 35 % | 35 % | 36 % | 35 % |
| event-director | 4 cores | 15 % | 18 % | 21 % | 23 % | 28 % |
| Valkey **(single-threaded)** | 1 core | 25 % | 27 % | 22 % | 27 % | 26 % |
| TMS | 2 cores | 12 % | 14 % | 16 % | 18 % | 16 % |
| busiest rule | 1 core | 7 % | 8 % | 10 % | 12 % | 14 % |
| event-flow | 1 core | 6 % | 7 % | 8 % | 9 % | 10 % |
| *core host overall* | 16 cores | 55.7 % | 63 % | 68.4 % | 73.2 % | 76.9 % |

| | 24/s | 30/s | 36/s | 42/s | 48/s |
|---|---:|---:|---:|---:|---:|
| round trip mean | 105 ms | 786 ms | 7776 ms | 8455 ms | 8966 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % | 68.0 % |
| SLA | ✅ | ❌ | ❌ | ❌ | ❌ |

**Breaking point: above 24 txn/s.** At that rate the most loaded service is **NATS at 36 % of its assigned CPU** — and it is single-threaded, so it cannot be given more.

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **24 txn/s** (+0 vs item-46-tms-response) |
| Lossless throughput | 42 txn/s |
| Overall completion | 91.5 % (7408/8100) |
| pacs002 rows before run | 468,599 |
| Valkey fan-in leaks | 1292 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 23.95 | 1080 | 1080 | 100.0 % | **105.1** | 75.2 | 303.1 | 605.1 | ✅ pass |
| 30/s | 29.93 | 1350 | 1350 | 100.0 % | **785.9** | 506.4 | 1984.3 | 2184.8 | ❌ fail |
| 36/s | 35.92 | 1620 | 1620 | 100.0 % | **7776.2** | 5869.6 | 20558.6 | 24177.4 | ❌ fail |
| 42/s | 41.91 | 1890 | 1890 | 100.0 % | **8455.2** | 9856.0 | 12209.9 | 12408.9 | ❌ fail |
| 48/s | 47.91 | 2160 | 1468 | 68.0 % | **8965.5** | 8841.5 | 14019.2 | 14589.2 | ❌ fail |

## Per-service breakdown

Measured at **24 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **55.7 % busy** (44.3 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 118.19 ms
tadp-1     │██████████████████▌                     │ 54.78 ms
ed-1       │████████▉                               │ 26.16 ms
nats-1     │█████▍                                  │ 16.04 ms
valkey-1   │███▉                                    │ 11.27 ms
tms-1      │███▊                                    │ 11.13 ms
rule-007-1 │█                                       │ 3.04 ms
rule-075-1 │█                                       │ 2.84 ms
rule-076-1 │█                                       │ 2.82 ms
rule-018-1 │█                                       │ 2.78 ms
rule-078-1 │▉                                       │ 2.76 ms
rule-003-1 │▉                                       │ 2.76 ms
rule-045-1 │▉                                       │ 2.75 ms
rule-001-1 │▉                                       │ 2.75 ms
…          │                                        │ 69.75 ms in 28 more
```

Total across all containers: **329.8 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **4.3 % busy** (95.7 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 22.36 ms
```

Total across all containers: **22.4 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 1080 transactions. Sum of means: **85.4 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.32 ms
020@1.0.0 │███████████████████████████▎            │ 2.95 ms
074@1.0.0 │██████████████████████████▏             │ 2.83 ms
018@1.0.0 │██████████████████████████▏             │ 2.82 ms
048@1.0.0 │█████████████████████████▊              │ 2.78 ms
021@1.0.0 │█████████████████████████▊              │ 2.78 ms
008@1.0.0 │█████████████████████████▍              │ 2.75 ms
075@1.0.0 │█████████████████████████▍              │ 2.75 ms
006@1.0.0 │█████████████████████████▏              │ 2.72 ms
004@1.0.0 │█████████████████████████               │ 2.70 ms
054@1.0.0 │████████████████████████▋               │ 2.66 ms
011@1.0.0 │████████████████████████▎               │ 2.62 ms
010@1.0.0 │████████████████████████▎               │ 2.62 ms
003@1.0.0 │████████████████████████                │ 2.59 ms
028@1.0.0 │███████████████████████▉                │ 2.58 ms
…         │                                        │ 42.99 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 1080 | 4.32 | 8.20 | 119.95 |
| 020@1.0.0 | 1080 | 2.95 | 5.85 | 149.93 |
| 074@1.0.0 | 1080 | 2.83 | 5.39 | 97.55 |
| 018@1.0.0 | 1080 | 2.82 | 5.40 | 159.89 |
| 048@1.0.0 | 1080 | 2.78 | 6.10 | 117.15 |
| 021@1.0.0 | 1080 | 2.78 | 5.96 | 106.96 |
| 008@1.0.0 | 1080 | 2.75 | 5.52 | 99.41 |
| 075@1.0.0 | 1080 | 2.75 | 5.23 | 128.65 |
| 006@1.0.0 | 1080 | 2.72 | 5.84 | 103.89 |
| 004@1.0.0 | 1080 | 2.70 | 5.80 | 115.06 |
| 054@1.0.0 | 1080 | 2.66 | 5.66 | 97.92 |
| 011@1.0.0 | 1080 | 2.62 | 5.74 | 133.64 |
| 010@1.0.0 | 1080 | 2.62 | 5.97 | 130.47 |
| 003@1.0.0 | 1080 | 2.59 | 5.73 | 105.02 |
| 028@1.0.0 | 1080 | 2.58 | 6.05 | 112.63 |
| 063@1.0.0 | 1080 | 2.57 | 5.24 | 112.41 |
| 076@1.0.0 | 1080 | 2.52 | 5.12 | 123.78 |
| 001@1.0.0 | 1080 | 2.50 | 5.37 | 98.38 |
| 024@1.0.0 | 1080 | 2.48 | 5.12 | 121.41 |
| 026@1.0.0 | 1080 | 2.46 | 5.21 | 95.97 |
| 078@1.0.0 | 1080 | 2.45 | 5.73 | 108.44 |
| 027@1.0.0 | 1080 | 2.44 | 5.06 | 147.17 |
| 044@1.0.0 | 1080 | 2.41 | 4.77 | 90.58 |
| 083@1.0.0 | 1080 | 2.40 | 5.25 | 130.00 |
| 084@1.0.0 | 1080 | 2.40 | 4.95 | 144.96 |
| 030@1.0.0 | 1080 | 2.38 | 5.14 | 83.55 |
| 045@1.0.0 | 1080 | 2.35 | 5.28 | 102.92 |
| 025@1.0.0 | 1080 | 2.35 | 4.46 | 151.45 |
| 090@1.0.0 | 1080 | 2.34 | 4.93 | 112.47 |
| 002@1.0.0 | 1080 | 2.30 | 5.19 | 147.89 |
| 016@1.0.0 | 1080 | 2.27 | 5.29 | 130.36 |
| 017@1.0.0 | 1080 | 2.22 | 4.78 | 94.34 |
| EFRuP@1.0.0 | 1080 | 1.99 | 5.61 | 13.66 |
| 091@1.0.0 | 1080 | 0.14 | 0.20 | 0.55 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 7.7 | 2.4 | 0.7 | 7.8 | 18.7 |
| 30/s | 10.0 | 2.5 | 3.7 | 42.3 | 34.8 |
| 36/s | 10.5 | 2.6 | 7.6 | 94.0 | 32.8 |
| 42/s | 11.6 | 2.5 | 11.8 | 47.5 | 65.9 |
| 48/s | 16.3 | 3.3 | 17.9 | 81.3 | 219.4 |

```
TMS dataprep   │████████████████▌                       │ 7.70 ms
event-director │█████▏                                  │ 2.40 ms
typology-proc  │████████████████▋                       │ 7.80 ms
TADProc        │████████████████████████████████████████│ 18.70 ms
```

Stages sum to **36.6 ms** against a **105.1 ms** mean round trip — **65 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-46-tms-response`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 24/s | 84.3 ms | 105.1 ms | +25 % ❌ |
| 48/s | 7563.8 ms | 8965.5 ms | +19 % ❌ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-47-breaking-point/metrics.json`. Raw evidence in `evidence/`.*
