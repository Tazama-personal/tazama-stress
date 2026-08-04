# item-08-confirm24 — confirm 24 txn/s with batching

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

Round trip mean **62.9 ms**, completion **100.0 %**, compared against `item-07-batching` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 28 % | ███░░░░░░░ of 8 cores | 1.7 | -15% | 97.83 · |
| 33 rules (busiest: rule-054) | 9 % | █░░░░░░░░░ of 33 cores | — | | 87.57 |
| TADProc | 18 % | ██░░░░░░░░ of 4 cores | 20.7 | -12% | 30.83 · |
| event-director | 15 % | ██░░░░░░░░ of 4 cores | 2.3 | · | 26.21 · |
| PostgreSQL | — |   | — | | 23.30 -27% |
| NATS | 32 % | ███░░░░░░░ of 1 core | — | | 14.10 · |
| Valkey | 22 % | ██░░░░░░░░ of 1 core | — | | 9.45 · |
| TMS | 10 % | █░░░░░░░░░ of 2 cores | 5.7 | -11% | 8.56 · |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.55 · |
| postgres | — |   | — | | 0.71 +6% |
| hasura | — |   | — | | 0.62 -6% |

Core host **49.4 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **84.6 messages in / 84.6 out per transaction**, **531 KB in / 531 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 24/s | 30/s |
|---|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 32 % | 37 % |
| typology-proc | 8 cores | 28 % | 32 % |
| Valkey **(single-threaded)** | 1 core | 22 % | 23 % |
| TADProc | 4 cores | 18 % | 21 % |
| event-director | 4 cores | 15 % | 18 % |
| TMS | 2 cores | 10 % | 10 % |
| busiest rule | 1 core | 9 % | 9 % |
| event-flow | 1 core | 6 % | 7 % |
| *core host overall* | 16 cores | 49.4 % | 57.2 % |

| | 24/s | 30/s |
|---|---:|---:|
| round trip mean | 63 ms | 77 ms |
| completion | 100.0 % | 100.0 % |
| SLA | ✅ | ❌ |

**Breaking point: above 24 txn/s.** At that rate the most loaded service is **NATS at 32 % of its assigned CPU** — and it is single-threaded, so it cannot be given more.

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **24 txn/s** (+6 vs item-07-batching) |
| Lossless throughput | 30 txn/s |
| Overall completion | 100.0 % (4860/4860) |
| pacs002 rows before run | 509,921 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 23.96 | 2160 | 2160 | 100.0 % | **62.9** | 56.3 | 99.0 | 161.6 | ✅ pass |
| 30/s | 29.94 | 2700 | 2700 | 100.0 % | **77.3** | 67.5 | 153.0 | 225.9 | ❌ fail |

## Per-service breakdown

Measured at **30 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **57.2 % busy** (42.8 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 89.62 ms
tadp-1     │████████████▉                           │ 28.81 ms
ed-1       │███████████▏                            │ 24.87 ms
nats-1     │█████▋                                  │ 12.69 ms
valkey-1   │███▋                                    │ 8.03 ms
tms-1      │███▏                                    │ 7.06 ms
rule-020-1 │█▍                                      │ 3.03 ms
rule-010-1 │█▍                                      │ 2.99 ms
rule-007-1 │█▍                                      │ 2.98 ms
rule-075-1 │█▍                                      │ 2.96 ms
rule-011-1 │█▍                                      │ 2.96 ms
rule-063-1 │█▎                                      │ 2.93 ms
rule-048-1 │█▎                                      │ 2.93 ms
rule-054-1 │█▎                                      │ 2.92 ms
…          │                                        │ 66.97 ms in 28 more
```

Total across all containers: **261.8 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **7.6 % busy** (92.4 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 35.26 ms
```

Total across all containers: **35.3 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2700 transactions. Sum of means: **99.6 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.50 ms
020@1.0.0 │███████████████████████████████████████▋│ 4.45 ms
048@1.0.0 │████████████████████████████████████▊   │ 4.13 ms
021@1.0.0 │████████████████████████████████████▊   │ 4.13 ms
054@1.0.0 │████████████████████████████████████▏   │ 4.07 ms
074@1.0.0 │████████████████████████████████████▏   │ 4.06 ms
063@1.0.0 │████████████████████████████████████    │ 4.04 ms
006@1.0.0 │██████████████████████████████████▎     │ 3.85 ms
075@1.0.0 │██████████████████████████████████      │ 3.82 ms
018@1.0.0 │████████████████████████████████        │ 3.60 ms
011@1.0.0 │████████████████████████████▉           │ 3.24 ms
010@1.0.0 │████████████████████████████            │ 3.15 ms
008@1.0.0 │███████████████████████████▍            │ 3.08 ms
003@1.0.0 │██████████████████████████▋             │ 3.00 ms
004@1.0.0 │█████████████████████████▎              │ 2.83 ms
…         │                                        │ 43.62 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2700 | 4.50 | 8.51 | 198.38 |
| 020@1.0.0 | 2700 | 4.45 | 7.50 | 141.54 |
| 048@1.0.0 | 2700 | 4.13 | 7.41 | 102.18 |
| 021@1.0.0 | 2700 | 4.13 | 7.28 | 128.53 |
| 054@1.0.0 | 2700 | 4.07 | 6.97 | 175.61 |
| 074@1.0.0 | 2700 | 4.06 | 7.17 | 125.34 |
| 063@1.0.0 | 2700 | 4.04 | 6.72 | 187.03 |
| 006@1.0.0 | 2700 | 3.85 | 6.81 | 94.61 |
| 075@1.0.0 | 2700 | 3.82 | 6.55 | 54.09 |
| 018@1.0.0 | 2700 | 3.60 | 6.97 | 79.12 |
| 011@1.0.0 | 2700 | 3.24 | 5.95 | 116.27 |
| 010@1.0.0 | 2700 | 3.15 | 6.08 | 71.92 |
| 008@1.0.0 | 2700 | 3.08 | 6.12 | 77.13 |
| 003@1.0.0 | 2700 | 3.00 | 5.87 | 171.16 |
| 004@1.0.0 | 2700 | 2.83 | 5.53 | 137.03 |
| 001@1.0.0 | 2700 | 2.78 | 5.48 | 128.34 |
| 076@1.0.0 | 2700 | 2.69 | 5.43 | 125.09 |
| 026@1.0.0 | 2700 | 2.60 | 5.06 | 237.32 |
| 030@1.0.0 | 2700 | 2.54 | 5.12 | 90.28 |
| 016@1.0.0 | 2700 | 2.49 | 5.05 | 78.20 |
| 045@1.0.0 | 2700 | 2.49 | 5.50 | 104.80 |
| 044@1.0.0 | 2700 | 2.48 | 5.16 | 64.96 |
| 017@1.0.0 | 2700 | 2.46 | 4.79 | 133.61 |
| 028@1.0.0 | 2700 | 2.42 | 5.25 | 94.69 |
| 084@1.0.0 | 2700 | 2.39 | 5.33 | 175.94 |
| 078@1.0.0 | 2700 | 2.38 | 5.26 | 109.27 |
| 024@1.0.0 | 2700 | 2.37 | 5.03 | 162.00 |
| 027@1.0.0 | 2700 | 2.36 | 5.36 | 234.96 |
| 025@1.0.0 | 2700 | 2.35 | 4.96 | 235.29 |
| 090@1.0.0 | 2700 | 2.33 | 5.14 | 91.67 |
| 083@1.0.0 | 2700 | 2.32 | 5.00 | 165.37 |
| 002@1.0.0 | 2700 | 2.11 | 4.67 | 130.25 |
| EFRuP@1.0.0 | 2700 | 1.90 | 5.29 | 17.97 |
| 091@1.0.0 | 2700 | 0.15 | 0.22 | 4.66 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 5.7 | 2.3 | 0.5 | 1.7 | 20.7 |
| 30/s | 7.5 | 2.3 | 0.5 | 3.1 | 30.1 |

```
TMS dataprep   │██████████                              │ 7.50 ms
event-director │███                                     │ 2.30 ms
typology-proc  │████▏                                   │ 3.10 ms
TADProc        │████████████████████████████████████████│ 30.10 ms
```

Stages sum to **43.0 ms** against a **77.3 ms** mean round trip — **44 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-07-batching`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 24/s | 69.0 ms | 62.9 ms | -9 % ✅ |
| 30/s | 90.3 ms | 77.3 ms | -14 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-08-confirm24/metrics.json`. Raw evidence in `evidence/`.*
