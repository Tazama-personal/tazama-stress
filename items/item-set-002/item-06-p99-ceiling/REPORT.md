# item-06-p99-ceiling — p99 gate: find the real ceiling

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

Round trip mean **59.4 ms**, completion **100.0 %**, compared against `item-05-tp-slim` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 26 % | ███░░░░░░░ of 8 cores | 1.9 | -10% | 122.76 · |
| 33 rules (busiest: rule-007) | 6 % | █░░░░░░░░░ of 33 cores | — | | 91.19 · |
| TADProc | 16 % | ██░░░░░░░░ of 4 cores | 7.6 | -23% | 37.92 · |
| event-director | 12 % | █░░░░░░░░░ of 4 cores | 2.4 | +4% | 27.22 +4% |
| PostgreSQL | — |   | — | | 22.26 -18% |
| NATS | 31 % | ███░░░░░░░ of 1 core | — | | 17.74 +3% |
| Valkey | 19 % | ██░░░░░░░░ of 1 core | — | | 11.13 · |
| TMS | 8 % | █░░░░░░░░░ of 2 cores | 4.4 | -12% | 9.08 +27% |
| event-flow | 5 % | ░░░░░░░░░░ of 1 core | — | | 2.70 · |
| hasura | — |   | — | | 0.90 +14% |
| postgres | — |   | — | | 0.89 -8% |

Core host **43.4 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **557.6 KB in / 557.6 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 18/s | 24/s | 30/s | 36/s |
|---|---:|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 31 % | 38 % | 41 % | 41 % |
| typology-proc | 8 cores | 26 % | 34 % | 38 % | 41 % |
| TADProc | 4 cores | 16 % | 23 % | 26 % | 27 % |
| Valkey **(single-threaded)** | 1 core | 19 % | 23 % | 24 % | 24 % |
| event-director | 4 cores | 12 % | 16 % | 19 % | 23 % |
| TMS | 2 cores | 8 % | 9 % | 11 % | 12 % |
| busiest rule | 1 core | 6 % | 8 % | 10 % | 12 % |
| event-flow | 1 core | 5 % | 6 % | 7 % | 8 % |
| *core host overall* | 16 cores | 43.4 % | 56.6 % | 64 % | 69.7 % |

| | 18/s | 24/s | 30/s | 36/s |
|---|---:|---:|---:|---:|
| round trip mean | 59 ms | 92 ms | 187 ms | 473 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % |
| SLA | ✅ | ❌ | ❌ | ❌ |

**Breaking point: above 18 txn/s.** At that rate the most loaded service is **NATS at 31 % of its assigned CPU** — and it is single-threaded, so it cannot be given more.

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **18 txn/s** |
| Lossless throughput | 36 txn/s |
| Overall completion | 100.0 % (9720/9720) |
| pacs002 rows before run | 493,401 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 18/s | 17.97 | 1620 | 1620 | 100.0 % | **59.4** | 56.5 | 84.6 | 107.7 | ✅ pass |
| 24/s | 23.96 | 2160 | 2160 | 100.0 % | **91.8** | 77.2 | 173.7 | 419.3 | ❌ fail |
| 30/s | 29.95 | 2700 | 2700 | 100.0 % | **187.1** | 90.6 | 267.7 | 2825.3 | ❌ fail |
| 36/s | 35.93 | 3240 | 3240 | 100.0 % | **473.0** | 248.5 | 1303.0 | 1796.5 | ❌ fail |

## Per-service breakdown

Measured at **30 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **64.0 % busy** (36.0 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 106.07 ms
tadp-1     │█████████████▌                          │ 35.77 ms
ed-1       │██████████                              │ 26.51 ms
nats-1     │█████▍                                  │ 14.33 ms
valkey-1   │███▏                                    │ 8.27 ms
tms-1      │██▊                                     │ 7.33 ms
rule-010-1 │█▎                                      │ 3.44 ms
rule-011-1 │█▎                                      │ 3.36 ms
rule-020-1 │█▎                                      │ 3.36 ms
rule-048-1 │█▎                                      │ 3.33 ms
rule-054-1 │█▎                                      │ 3.27 ms
rule-063-1 │█▎                                      │ 3.22 ms
rule-075-1 │█▎                                      │ 3.19 ms
rule-007-1 │█▏                                      │ 3.05 ms
…          │                                        │ 69.92 ms in 28 more
```

Total across all containers: **294.4 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **9.2 % busy** (90.8 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 43.67 ms
```

Total across all containers: **43.7 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2700 transactions. Sum of means: **131.9 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 6.47 ms
021@1.0.0 │████████████████████████████████████▌   │ 5.91 ms
048@1.0.0 │████████████████████████████████████▌   │ 5.90 ms
020@1.0.0 │██████████████████████████████████▋     │ 5.60 ms
054@1.0.0 │█████████████████████████████████▉      │ 5.47 ms
063@1.0.0 │█████████████████████████████████▊      │ 5.46 ms
006@1.0.0 │█████████████████████████████████▏      │ 5.37 ms
075@1.0.0 │████████████████████████████████▉       │ 5.32 ms
074@1.0.0 │███████████████████████████████▍        │ 5.08 ms
018@1.0.0 │██████████████████████████████          │ 4.84 ms
001@1.0.0 │███████████████████████████             │ 4.36 ms
010@1.0.0 │██████████████████████████▍             │ 4.26 ms
028@1.0.0 │█████████████████████████▎              │ 4.09 ms
030@1.0.0 │█████████████████████████▏              │ 4.07 ms
011@1.0.0 │█████████████████████████               │ 4.04 ms
…         │                                        │ 55.65 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2700 | 6.47 | 8.68 | 615.70 |
| 021@1.0.0 | 2700 | 5.91 | 8.58 | 391.65 |
| 048@1.0.0 | 2700 | 5.90 | 8.62 | 445.19 |
| 020@1.0.0 | 2700 | 5.60 | 8.66 | 377.11 |
| 054@1.0.0 | 2700 | 5.47 | 8.14 | 348.60 |
| 063@1.0.0 | 2700 | 5.46 | 8.05 | 346.13 |
| 006@1.0.0 | 2700 | 5.37 | 7.90 | 326.70 |
| 075@1.0.0 | 2700 | 5.32 | 8.09 | 399.69 |
| 074@1.0.0 | 2700 | 5.08 | 7.76 | 433.15 |
| 018@1.0.0 | 2700 | 4.84 | 7.21 | 488.50 |
| 001@1.0.0 | 2700 | 4.36 | 5.66 | 519.55 |
| 010@1.0.0 | 2700 | 4.26 | 7.16 | 335.75 |
| 028@1.0.0 | 2700 | 4.09 | 5.78 | 556.31 |
| 030@1.0.0 | 2700 | 4.07 | 5.34 | 493.75 |
| 011@1.0.0 | 2700 | 4.04 | 6.83 | 278.23 |
| 003@1.0.0 | 2700 | 3.98 | 6.50 | 340.45 |
| 044@1.0.0 | 2700 | 3.93 | 5.43 | 499.54 |
| 008@1.0.0 | 2700 | 3.68 | 6.19 | 298.06 |
| 004@1.0.0 | 2700 | 3.32 | 5.86 | 300.96 |
| 017@1.0.0 | 2700 | 3.29 | 6.02 | 284.97 |
| 045@1.0.0 | 2700 | 3.23 | 5.62 | 473.56 |
| 076@1.0.0 | 2700 | 3.19 | 5.70 | 287.74 |
| 084@1.0.0 | 2700 | 3.08 | 5.18 | 508.15 |
| 016@1.0.0 | 2700 | 2.98 | 5.69 | 262.24 |
| 002@1.0.0 | 2700 | 2.98 | 5.14 | 405.22 |
| 025@1.0.0 | 2700 | 2.97 | 5.42 | 334.10 |
| 027@1.0.0 | 2700 | 2.93 | 5.12 | 334.83 |
| 078@1.0.0 | 2700 | 2.87 | 5.31 | 309.14 |
| 024@1.0.0 | 2700 | 2.84 | 5.46 | 285.08 |
| 090@1.0.0 | 2700 | 2.83 | 5.53 | 432.91 |
| 026@1.0.0 | 2700 | 2.78 | 5.36 | 302.55 |
| 083@1.0.0 | 2700 | 2.43 | 5.50 | 175.03 |
| EFRuP@1.0.0 | 2700 | 2.02 | 5.84 | 17.23 |
| 091@1.0.0 | 2700 | 0.33 | 0.21 | 178.16 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 18/s | 4.4 | 2.4 | 0.7 | 1.9 | 7.6 |
| 24/s | 7.9 | 2.8 | 0.7 | 4.3 | 15.6 |
| 30/s | 7.6 | 2.5 | 0.8 | 7.9 | 18.0 |
| 36/s | 9.9 | 2.4 | 3.0 | 30.8 | 31.4 |

```
TMS dataprep   │████████████████▉                       │ 7.60 ms
event-director │█████▌                                  │ 2.50 ms
typology-proc  │█████████████████▌                      │ 7.90 ms
TADProc        │████████████████████████████████████████│ 18.00 ms
```

Stages sum to **36.0 ms** against a **187.1 ms** mean round trip — **81 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

> ⚠ Above ~70 % unattributed with nothing saturated, the cost is usually in-process work no stage timer covers. That signature is how the APM agent was found.

## Against `item-05-tp-slim`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 18/s | 63.4 ms | 59.4 ms | -6 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-06-p99-ceiling/metrics.json`. Raw evidence in `evidence/`.*
