# item-46-tms-response — TMS: no response re-serialisation

### Latency vs arrival rate

![Latency vs arrival rate](charts/latency.png)

### CPU per service, per transaction

![CPU per service, per transaction](charts/services.png)

### Per-rule processing time

![Per-rule processing time](charts/rules.png)

### Pipeline stages (p95)

![Pipeline stages (p95)](charts/stages.png)

## Per-service milliseconds @ 24 txn/s

Round trip mean **84.3 ms**, completion **100.0 %**, compared against `item-45-tp-indexed` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 33 % | ███░░░░░░░ of 8 cores | 4.3 | -70% | 110.14 -11% |
| 33 rules (busiest: rule-007) | 7 % | █░░░░░░░░░ of 33 cores | — | | 85.97 · |
| TADProc | 31 % | ███░░░░░░░ of 4 cores | 15.3 | -52% | 51.17 -2% |
| event-director | 16 % | ██░░░░░░░░ of 4 cores | 2.3 | · | 26.23 -9% |
| PostgreSQL | — |   | — | | 22.56 · |
| NATS | 37 % | ████░░░░░░ of 1 core | — | | 15.29 · |
| Valkey | 27 % | ███░░░░░░░ of 1 core | — | | 11.09 +9% |
| TMS | 12 % | █░░░░░░░░░ of 2 cores | 7.3 | +16% | 10.29 +48% |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.47 · |
| postgres | — |   | — | | 0.65 +14% |
| hasura | — |   | — | | 0.52 -24% |

Core host **53.1 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **730 KB in / 730 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **24 txn/s** (+0 vs item-45-tp-indexed) |
| Lossless throughput | 24 txn/s |
| Overall completion | 78.6 % (2546/3240) |
| pacs002 rows before run | 465,239 |
| Valkey fan-in leaks | 1374 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 23.96 | 1080 | 1080 | 100.0 % | **84.3** | 71.4 | 156.5 | 313.4 | ✅ pass |
| 48/s | 47.93 | 2160 | 1466 | 67.9 % | **7563.8** | 7725.9 | 13841.9 | 14725.3 | ❌ fail |

## Per-service breakdown

Measured at **24 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **53.1 % busy** (46.9 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 110.14 ms
tadp-1     │██████████████████▋                     │ 51.17 ms
ed-1       │█████████▌                              │ 26.23 ms
nats-1     │█████▌                                  │ 15.29 ms
valkey-1   │████                                    │ 11.09 ms
tms-1      │███▊                                    │ 10.29 ms
rule-007-1 │█▏                                      │ 2.95 ms
rule-010-1 │█                                       │ 2.73 ms
rule-011-1 │█                                       │ 2.71 ms
rule-048-1 │█                                       │ 2.70 ms
rule-083-1 │█                                       │ 2.69 ms
rule-016-1 │█                                       │ 2.67 ms
rule-020-1 │█                                       │ 2.66 ms
rule-063-1 │█                                       │ 2.64 ms
…          │                                        │ 67.86 ms in 28 more
```

Total across all containers: **313.8 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **4.3 % busy** (95.7 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 22.56 ms
```

Total across all containers: **22.6 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 1080 transactions. Sum of means: **89 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.69 ms
048@1.0.0 │█████████████████████████▌              │ 2.99 ms
074@1.0.0 │█████████████████████████▎              │ 2.96 ms
010@1.0.0 │█████████████████████████▏              │ 2.95 ms
008@1.0.0 │█████████████████████████               │ 2.94 ms
020@1.0.0 │████████████████████████▉               │ 2.92 ms
006@1.0.0 │████████████████████████▍               │ 2.86 ms
021@1.0.0 │████████████████████████▏               │ 2.83 ms
030@1.0.0 │████████████████████████                │ 2.81 ms
003@1.0.0 │███████████████████████▋                │ 2.77 ms
018@1.0.0 │███████████████████████▌                │ 2.75 ms
054@1.0.0 │███████████████████████▌                │ 2.75 ms
044@1.0.0 │███████████████████████▎                │ 2.73 ms
075@1.0.0 │███████████████████████▎                │ 2.73 ms
090@1.0.0 │███████████████████████▏                │ 2.72 ms
…         │                                        │ 44.55 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 1080 | 4.69 | 9.28 | 118.89 |
| 048@1.0.0 | 1080 | 2.99 | 6.39 | 65.44 |
| 074@1.0.0 | 1080 | 2.96 | 5.79 | 55.42 |
| 010@1.0.0 | 1080 | 2.95 | 6.11 | 231.08 |
| 008@1.0.0 | 1080 | 2.94 | 5.36 | 74.60 |
| 020@1.0.0 | 1080 | 2.92 | 6.09 | 72.50 |
| 006@1.0.0 | 1080 | 2.86 | 5.48 | 90.24 |
| 021@1.0.0 | 1080 | 2.83 | 5.88 | 58.56 |
| 030@1.0.0 | 1080 | 2.81 | 5.35 | 221.17 |
| 003@1.0.0 | 1080 | 2.77 | 5.69 | 64.62 |
| 018@1.0.0 | 1080 | 2.75 | 5.69 | 89.23 |
| 054@1.0.0 | 1080 | 2.75 | 5.25 | 80.97 |
| 044@1.0.0 | 1080 | 2.73 | 5.12 | 219.27 |
| 075@1.0.0 | 1080 | 2.73 | 5.86 | 61.28 |
| 090@1.0.0 | 1080 | 2.72 | 5.46 | 208.46 |
| 024@1.0.0 | 1080 | 2.71 | 5.18 | 204.68 |
| 063@1.0.0 | 1080 | 2.69 | 5.07 | 54.41 |
| 011@1.0.0 | 1080 | 2.63 | 5.64 | 52.57 |
| 004@1.0.0 | 1080 | 2.61 | 5.34 | 62.89 |
| 001@1.0.0 | 1080 | 2.59 | 5.41 | 46.03 |
| 026@1.0.0 | 1080 | 2.54 | 5.18 | 44.51 |
| 076@1.0.0 | 1080 | 2.54 | 5.12 | 63.28 |
| 084@1.0.0 | 1080 | 2.54 | 5.80 | 69.96 |
| 027@1.0.0 | 1080 | 2.54 | 5.58 | 50.56 |
| 028@1.0.0 | 1080 | 2.51 | 5.47 | 57.66 |
| 078@1.0.0 | 1080 | 2.50 | 5.39 | 59.51 |
| 016@1.0.0 | 1080 | 2.42 | 5.25 | 60.87 |
| 083@1.0.0 | 1080 | 2.40 | 5.49 | 52.09 |
| 045@1.0.0 | 1080 | 2.39 | 4.89 | 47.97 |
| 017@1.0.0 | 1080 | 2.39 | 5.12 | 63.65 |
| 025@1.0.0 | 1080 | 2.30 | 4.70 | 60.69 |
| 002@1.0.0 | 1080 | 2.20 | 4.91 | 48.37 |
| EFRuP@1.0.0 | 1080 | 1.90 | 5.16 | 19.27 |
| 091@1.0.0 | 1080 | 0.14 | 0.20 | 2.50 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 7.3 | 2.3 | 0.7 | 4.3 | 15.3 |
| 48/s | 13.5 | 2.7 | 14.2 | 100.4 | 162.1 |

```
TMS dataprep   │███████████████████▏                    │ 7.30 ms
event-director │██████                                  │ 2.30 ms
typology-proc  │███████████▎                            │ 4.30 ms
TADProc        │████████████████████████████████████████│ 15.30 ms
```

Stages sum to **29.2 ms** against a **84.3 ms** mean round trip — **65 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-45-tp-indexed`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 24/s | 158.8 ms | 84.3 ms | -47 % ✅ |
| 48/s | 14922.3 ms | 7563.8 ms | -49 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-46-tms-response/metrics.json`. Raw evidence in `evidence/`.*
