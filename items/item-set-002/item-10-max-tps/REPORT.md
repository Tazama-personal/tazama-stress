# item-10-max-tps — bisect the exact ceiling: 26 and 28 txn/s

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

## Per-service milliseconds @ 26 txn/s

Round trip mean **65.7 ms**, completion **100.0 %**, compared against `item-08-confirm24` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 30 % | ███░░░░░░░ of 8 cores | 1.8 | | 95.77 |
| 33 rules (busiest: rule-007) | 8 % | █░░░░░░░░░ of 33 cores | — | | 89.39 |
| TADProc | 19 % | ██░░░░░░░░ of 4 cores | 23.4 | | 29.70 |
| event-director | 16 % | ██░░░░░░░░ of 4 cores | 2.3 | | 25.73 |
| PostgreSQL | — |   | — | | 25.11 |
| NATS | 2 % | ░░░░░░░░░░ of 16 cores | — | | 13.63 |
| Valkey | 22 % | ██░░░░░░░░ of 1 core | — | | 8.78 |
| TMS | 10 % | █░░░░░░░░░ of 2 cores | 6.6 | | 7.65 |
| event-flow | 7 % | █░░░░░░░░░ of 1 core | — | | 2.62 |
| hasura | — |   | — | | 0.59 |
| postgres | — |   | — | | 0.58 |

Core host **52.3 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **84.3 messages in / 84.3 out per transaction**, **530.6 KB in / 530.6 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 26/s | 28/s |
|---|---:|---:|---:|
| typology-proc | 8 cores | 30 % | 32 % |
| Valkey **(single-threaded)** | 1 core | 22 % | 23 % |
| TADProc | 4 cores | 19 % | 21 % |
| event-director | 4 cores | 16 % | 18 % |
| TMS | 2 cores | 10 % | 10 % |
| busiest rule | 1 core | 8 % | 9 % |
| event-flow | 1 core | 7 % | 7 % |
| NATS | 16 cores | 2 % | 2 % |
| *core host overall* | 16 cores | 52.3 % | 56.7 % |

| | 26/s | 28/s |
|---|---:|---:|
| round trip mean | 66 ms | 82 ms |
| completion | 100.0 % | 100.0 % |
| SLA | ✅ | ❌ |

**Breaking point: above 26 txn/s.** At that rate the most loaded service is **typology-proc at 30 % of its assigned CPU**.

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **26 txn/s** (+2 vs item-08-confirm24) |
| Lossless throughput | 28 txn/s |
| Overall completion | 100.0 % (4860/4860) |
| pacs002 rows before run | 523,161 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 26/s | 25.96 | 2340 | 2340 | 100.0 % | **65.7** | 58.4 | 116.0 | 154.8 | ✅ pass |
| 28/s | 27.96 | 2520 | 2520 | 100.0 % | **81.9** | 70.4 | 160.2 | 249.5 | ❌ fail |

## Per-service breakdown

Measured at **28 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **56.7 % busy** (43.3 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 95.37 ms
tadp-1     │████████████▊                           │ 30.34 ms
ed-1       │███████████▏                            │ 26.47 ms
nats-1     │█████▋                                  │ 13.28 ms
valkey-1   │███▋                                    │ 8.51 ms
tms-1      │███▏                                    │ 7.50 ms
rule-010-1 │█▍                                      │ 3.34 ms
rule-020-1 │█▍                                      │ 3.34 ms
rule-054-1 │█▍                                      │ 3.33 ms
rule-011-1 │█▍                                      │ 3.32 ms
rule-063-1 │█▍                                      │ 3.31 ms
rule-048-1 │█▍                                      │ 3.29 ms
rule-075-1 │█▍                                      │ 3.28 ms
rule-007-1 │█▍                                      │ 3.22 ms
…          │                                        │ 73.50 ms in 28 more
```

Total across all containers: **281.4 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **7.2 % busy** (92.8 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 35.89 ms
```

Total across all containers: **35.9 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2520 transactions. Sum of means: **108.3 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 4.88 ms
020@1.0.0 │██████████████████████████████████████▉ │ 4.74 ms
021@1.0.0 │████████████████████████████████████▌   │ 4.45 ms
048@1.0.0 │████████████████████████████████████▍   │ 4.44 ms
063@1.0.0 │████████████████████████████████████▎   │ 4.42 ms
054@1.0.0 │███████████████████████████████████▋    │ 4.35 ms
075@1.0.0 │██████████████████████████████████      │ 4.14 ms
074@1.0.0 │█████████████████████████████████▉      │ 4.13 ms
006@1.0.0 │████████████████████████████████▍       │ 3.95 ms
018@1.0.0 │██████████████████████████████          │ 3.66 ms
011@1.0.0 │█████████████████████████████▏          │ 3.55 ms
010@1.0.0 │████████████████████████████▌           │ 3.48 ms
008@1.0.0 │████████████████████████████▍           │ 3.47 ms
003@1.0.0 │██████████████████████████              │ 3.17 ms
030@1.0.0 │████████████████████████▌               │ 2.99 ms
…         │                                        │ 48.47 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2520 | 4.88 | 8.67 | 265.67 |
| 020@1.0.0 | 2520 | 4.74 | 8.05 | 256.79 |
| 021@1.0.0 | 2520 | 4.45 | 7.30 | 258.46 |
| 048@1.0.0 | 2520 | 4.44 | 7.76 | 197.55 |
| 063@1.0.0 | 2520 | 4.42 | 8.18 | 138.31 |
| 054@1.0.0 | 2520 | 4.35 | 7.53 | 194.19 |
| 075@1.0.0 | 2520 | 4.14 | 7.18 | 113.00 |
| 074@1.0.0 | 2520 | 4.13 | 7.08 | 117.03 |
| 006@1.0.0 | 2520 | 3.95 | 7.09 | 176.18 |
| 018@1.0.0 | 2520 | 3.66 | 6.59 | 139.22 |
| 011@1.0.0 | 2520 | 3.55 | 6.77 | 193.15 |
| 010@1.0.0 | 2520 | 3.48 | 6.76 | 167.21 |
| 008@1.0.0 | 2520 | 3.47 | 6.52 | 223.82 |
| 003@1.0.0 | 2520 | 3.17 | 6.04 | 231.99 |
| 030@1.0.0 | 2520 | 2.99 | 5.64 | 203.41 |
| 004@1.0.0 | 2520 | 2.97 | 5.59 | 184.80 |
| 001@1.0.0 | 2520 | 2.96 | 5.53 | 215.37 |
| 076@1.0.0 | 2520 | 2.96 | 5.63 | 182.54 |
| 017@1.0.0 | 2520 | 2.91 | 5.50 | 213.61 |
| 026@1.0.0 | 2520 | 2.91 | 5.76 | 246.50 |
| 025@1.0.0 | 2520 | 2.79 | 5.24 | 262.80 |
| 044@1.0.0 | 2520 | 2.77 | 5.49 | 195.36 |
| 090@1.0.0 | 2520 | 2.76 | 5.80 | 267.87 |
| 016@1.0.0 | 2520 | 2.75 | 5.16 | 131.30 |
| 078@1.0.0 | 2520 | 2.72 | 5.87 | 209.49 |
| 028@1.0.0 | 2520 | 2.63 | 5.42 | 187.36 |
| 045@1.0.0 | 2520 | 2.60 | 5.44 | 76.34 |
| 083@1.0.0 | 2520 | 2.55 | 5.55 | 137.52 |
| 027@1.0.0 | 2520 | 2.55 | 5.39 | 182.97 |
| 002@1.0.0 | 2520 | 2.55 | 5.42 | 226.19 |
| 024@1.0.0 | 2520 | 2.47 | 5.18 | 101.28 |
| 084@1.0.0 | 2520 | 2.47 | 5.46 | 125.34 |
| EFRuP@1.0.0 | 2520 | 1.97 | 5.25 | 52.72 |
| 091@1.0.0 | 2520 | 0.18 | 0.26 | 29.40 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 26/s | 6.6 | 2.3 | 0.5 | 1.8 | 23.4 |
| 28/s | 7.4 | 2.5 | 0.5 | 3.0 | 31.2 |

```
TMS dataprep   │█████████▌                              │ 7.40 ms
event-director │███▎                                    │ 2.50 ms
typology-proc  │███▉                                    │ 3.00 ms
TADProc        │████████████████████████████████████████│ 31.20 ms
```

Stages sum to **44.1 ms** against a **81.9 ms** mean round trip — **46 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-08-confirm24`

No overlapping rate stages, so no like-for-like latency comparison is possible.

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-10-max-tps/metrics.json`. Raw evidence in `evidence/`.*
