# discard — cold discard

### CPU per service, per transaction

![CPU per service, per transaction](charts/services.png)

### Per-rule processing time

![Per-rule processing time](charts/rules.png)

### Pipeline stages (p95)

![Pipeline stages (p95)](charts/stages.png)

## Per-service milliseconds @ 24 txn/s

Round trip mean **109.9 ms**, completion **100.0 %**.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 36 % | ████░░░░░░ of 8 cores | 10.3 | | 120.69 |
| 33 rules (busiest: rule-007) | 7 % | █░░░░░░░░░ of 33 cores | — | | 88.23 |
| TADProc | 32 % | ███░░░░░░░ of 4 cores | 17.8 | | 53.89 |
| event-director | 17 % | ██░░░░░░░░ of 4 cores | 2.6 | | 27.57 |
| PostgreSQL | — |   | — | | 22.40 |
| NATS | 37 % | ████░░░░░░ of 1 core | — | | 15.40 |
| Valkey | 29 % | ███░░░░░░░ of 1 core | — | | 11.95 |
| TMS | 13 % | █░░░░░░░░░ of 2 cores | 6.6 | | 11.22 |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.55 |
| hasura | — |   | — | | 0.61 |
| postgres | — |   | — | | 0.58 |

Core host **53.8 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **730 KB in / 730 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **24 txn/s** |
| Lossless throughput | 24 txn/s |
| Overall completion | 100.0 % (720/720) |
| pacs002 rows before run | 464,399 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 23.96 | 720 | 720 | 100.0 % | **109.9** | 82.9 | 285.5 | 408.3 | ✅ pass |

## Per-service breakdown

Measured at **24 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **53.8 % busy** (46.2 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 120.69 ms
tadp-1     │█████████████████▉                      │ 53.89 ms
ed-1       │█████████▏                              │ 27.57 ms
nats-1     │█████▏                                  │ 15.40 ms
valkey-1   │████                                    │ 11.95 ms
tms-1      │███▊                                    │ 11.22 ms
rule-007-1 │█                                       │ 3.00 ms
rule-010-1 │▉                                       │ 2.81 ms
rule-020-1 │▉                                       │ 2.79 ms
rule-074-1 │▉                                       │ 2.77 ms
rule-011-1 │▉                                       │ 2.75 ms
rule-048-1 │▉                                       │ 2.75 ms
rule-078-1 │▉                                       │ 2.73 ms
rule-076-1 │▉                                       │ 2.72 ms
…          │                                        │ 69.65 ms in 28 more
```

Total across all containers: **332.7 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **5.8 % busy** (94.2 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 22.40 ms
```

Total across all containers: **22.4 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 720 transactions. Sum of means: **85.3 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.40 ms
008@1.0.0 │██████████████████████████▋             │ 2.94 ms
074@1.0.0 │██████████████████████████▍             │ 2.91 ms
048@1.0.0 │█████████████████████████▊              │ 2.83 ms
020@1.0.0 │████████████████████████▊               │ 2.73 ms
004@1.0.0 │████████████████████████▊               │ 2.73 ms
021@1.0.0 │████████████████████████▋               │ 2.71 ms
006@1.0.0 │████████████████████████▋               │ 2.70 ms
063@1.0.0 │████████████████████████▏               │ 2.66 ms
011@1.0.0 │███████████████████████▉                │ 2.63 ms
054@1.0.0 │███████████████████████▌                │ 2.58 ms
003@1.0.0 │███████████████████████▍                │ 2.57 ms
076@1.0.0 │███████████████████████▎                │ 2.56 ms
078@1.0.0 │███████████████████████▎                │ 2.56 ms
001@1.0.0 │███████████████████████                 │ 2.53 ms
…         │                                        │ 43.24 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 720 | 4.40 | 8.58 | 128.54 |
| 008@1.0.0 | 720 | 2.94 | 6.26 | 56.39 |
| 074@1.0.0 | 720 | 2.91 | 5.56 | 104.67 |
| 048@1.0.0 | 720 | 2.83 | 5.37 | 97.55 |
| 020@1.0.0 | 720 | 2.73 | 5.67 | 58.14 |
| 004@1.0.0 | 720 | 2.73 | 5.98 | 86.92 |
| 021@1.0.0 | 720 | 2.71 | 5.97 | 57.61 |
| 006@1.0.0 | 720 | 2.70 | 5.19 | 61.59 |
| 063@1.0.0 | 720 | 2.66 | 5.35 | 95.12 |
| 011@1.0.0 | 720 | 2.63 | 5.87 | 68.73 |
| 054@1.0.0 | 720 | 2.58 | 5.35 | 68.94 |
| 003@1.0.0 | 720 | 2.57 | 5.44 | 76.60 |
| 076@1.0.0 | 720 | 2.56 | 5.66 | 81.26 |
| 078@1.0.0 | 720 | 2.56 | 5.39 | 86.60 |
| 001@1.0.0 | 720 | 2.53 | 5.64 | 38.34 |
| 030@1.0.0 | 720 | 2.52 | 5.59 | 45.87 |
| 075@1.0.0 | 720 | 2.52 | 5.22 | 49.67 |
| 018@1.0.0 | 720 | 2.50 | 5.06 | 63.89 |
| 028@1.0.0 | 720 | 2.48 | 5.43 | 63.80 |
| 026@1.0.0 | 720 | 2.48 | 5.45 | 52.17 |
| 027@1.0.0 | 720 | 2.48 | 5.83 | 74.46 |
| 044@1.0.0 | 720 | 2.45 | 5.44 | 67.70 |
| 090@1.0.0 | 720 | 2.43 | 5.15 | 58.33 |
| 017@1.0.0 | 720 | 2.42 | 5.24 | 69.63 |
| 045@1.0.0 | 720 | 2.40 | 4.94 | 108.22 |
| 010@1.0.0 | 720 | 2.40 | 5.02 | 66.73 |
| 016@1.0.0 | 720 | 2.38 | 4.84 | 79.92 |
| 084@1.0.0 | 720 | 2.38 | 5.24 | 80.22 |
| 025@1.0.0 | 720 | 2.38 | 5.39 | 88.96 |
| 002@1.0.0 | 720 | 2.37 | 5.89 | 67.85 |
| 024@1.0.0 | 720 | 2.36 | 4.75 | 62.08 |
| 083@1.0.0 | 720 | 2.34 | 5.12 | 71.49 |
| EFRuP@1.0.0 | 720 | 1.79 | 4.79 | 12.00 |
| 091@1.0.0 | 720 | 0.15 | 0.24 | 0.98 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 6.6 | 2.6 | 0.7 | 10.3 | 17.8 |

```
TMS dataprep   │██████████████▉                         │ 6.60 ms
event-director │█████▉                                  │ 2.60 ms
typology-proc  │███████████████████████▏                │ 10.30 ms
TADProc        │████████████████████████████████████████│ 17.80 ms
```

Stages sum to **37.3 ms** against a **109.9 ms** mean round trip — **66 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-46-tms-response/discard/metrics.json`. Raw evidence in `evidence/`.*
