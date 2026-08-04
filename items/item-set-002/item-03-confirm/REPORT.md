# item-03-confirm — confirm 12/18/24 with RDB off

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

## Per-service milliseconds @ 12 txn/s

Round trip mean **64.4 ms**, completion **100.0 %**, compared against `item-02-valkey-nosave` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 18 % | ██░░░░░░░░ of 8 cores | 2.3 | -8% | 129.60 · |
| 33 rules (busiest: rule-007) | 3 % | ░░░░░░░░░░ of 33 cores | — | | 91.99 -2% |
| TADProc | 15 % | █░░░░░░░░░ of 4 cores | 6.6 | -3% | 54.69 -2% |
| event-director | 8 % | █░░░░░░░░░ of 4 cores | 2.4 | -11% | 30.18 · |
| PostgreSQL | — |   | — | | 22.20 -7% |
| NATS | 20 % | ██░░░░░░░░ of 1 core | — | | 18.19 · |
| Valkey | 15 % | █░░░░░░░░░ of 1 core | — | | 13.53 · |
| TMS | 5 % | ░░░░░░░░░░ of 2 cores | 3.4 | · | 8.83 +23% |
| event-flow | 3 % | ░░░░░░░░░░ of 1 core | — | | 2.68 -3% |
| postgres | — |   | — | | 1.45 +9% |
| hasura | — |   | — | | 1.28 +15% |
| pgadmin | — |   | — | | 0.05 · |

Core host **30.2 % busy**, run queue **2**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 20 % | 29 % | 35 % |
| typology-proc | 8 cores | 18 % | 25 % | 31 % |
| TADProc | 4 cores | 15 % | 22 % | 29 % |
| Valkey **(single-threaded)** | 1 core | 15 % | 18 % | 21 % |
| event-director | 4 cores | 8 % | 11 % | 14 % |
| TMS | 2 cores | 5 % | 6 % | 8 % |
| busiest rule | 1 core | 3 % | 5 % | 7 % |
| event-flow | 1 core | 3 % | 4 % | 6 % |
| *core host overall* | 16 cores | 30.2 % | 42.6 % | 53.8 % |

| | 12/s | 18/s | 24/s |
|---|---:|---:|---:|
| round trip mean | 64 ms | 74 ms | 115 ms |
| completion | 100.0 % | 100.0 % | 100.0 % |
| SLA | ✅ | ❌ | ❌ |

**Breaking point: above 12 txn/s.** At that rate the most loaded service is **NATS at 20 % of its assigned CPU** — and it is single-threaded, so it cannot be given more.

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **12 txn/s** (+0 vs item-02-valkey-nosave) |
| Lossless throughput | 24 txn/s |
| Overall completion | 100.0 % (2430/2430) |
| pacs002 rows before run | 486,259 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 12/s | 11.98 | 540 | 540 | 100.0 % | **64.4** | 61.6 | 90.4 | 123.0 | ✅ pass |
| 18/s | 17.97 | 810 | 810 | 100.0 % | **73.5** | 61.3 | 120.1 | 351.4 | ❌ fail |
| 24/s | 23.95 | 1080 | 1080 | 100.0 % | **114.6** | 77.7 | 323.5 | 551.3 | ❌ fail |

## Per-service breakdown

Measured at **24 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **53.8 % busy** (46.2 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 114.61 ms
tadp-1     │██████████████████▎                     │ 52.28 ms
ed-1       │█████████▏                              │ 26.20 ms
nats-1     │█████▋                                  │ 15.98 ms
valkey-1   │███▎                                    │ 9.46 ms
tms-1      │██▋                                     │ 7.37 ms
rule-020-1 │█                                       │ 3.04 ms
rule-007-1 │█                                       │ 3.04 ms
rule-011-1 │█                                       │ 3.03 ms
rule-010-1 │█                                       │ 3.02 ms
rule-021-1 │█                                       │ 3.01 ms
rule-074-1 │█                                       │ 2.96 ms
rule-004-1 │█                                       │ 2.92 ms
rule-075-1 │█                                       │ 2.90 ms
…          │                                        │ 71.73 ms in 28 more
```

Total across all containers: **321.6 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **5.4 % busy** (94.6 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 30.62 ms
```

Total across all containers: **30.6 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 1080 transactions. Sum of means: **100.6 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 5.01 ms
020@1.0.0 │████████████████████████████████        │ 4.01 ms
021@1.0.0 │█████████████████████████████▌          │ 3.70 ms
074@1.0.0 │█████████████████████████████▍          │ 3.68 ms
048@1.0.0 │████████████████████████████▋           │ 3.59 ms
006@1.0.0 │████████████████████████████▎           │ 3.54 ms
054@1.0.0 │███████████████████████████▊            │ 3.48 ms
028@1.0.0 │███████████████████████████▋            │ 3.46 ms
063@1.0.0 │███████████████████████████▍            │ 3.43 ms
003@1.0.0 │███████████████████████████▏            │ 3.40 ms
075@1.0.0 │██████████████████████████▋             │ 3.33 ms
011@1.0.0 │██████████████████████████▍             │ 3.31 ms
010@1.0.0 │█████████████████████████▊              │ 3.23 ms
018@1.0.0 │█████████████████████████▍              │ 3.18 ms
008@1.0.0 │█████████████████████████               │ 3.13 ms
…         │                                        │ 47.11 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 1080 | 5.01 | 8.81 | 188.57 |
| 020@1.0.0 | 1080 | 4.01 | 7.22 | 139.50 |
| 021@1.0.0 | 1080 | 3.70 | 7.19 | 116.52 |
| 074@1.0.0 | 1080 | 3.68 | 6.83 | 124.66 |
| 048@1.0.0 | 1080 | 3.59 | 6.05 | 132.69 |
| 006@1.0.0 | 1080 | 3.54 | 6.95 | 112.86 |
| 054@1.0.0 | 1080 | 3.48 | 6.18 | 136.01 |
| 028@1.0.0 | 1080 | 3.46 | 5.78 | 228.83 |
| 063@1.0.0 | 1080 | 3.43 | 5.87 | 114.81 |
| 003@1.0.0 | 1080 | 3.40 | 6.63 | 223.39 |
| 075@1.0.0 | 1080 | 3.33 | 5.58 | 112.80 |
| 011@1.0.0 | 1080 | 3.31 | 6.12 | 170.85 |
| 010@1.0.0 | 1080 | 3.23 | 5.58 | 151.12 |
| 018@1.0.0 | 1080 | 3.18 | 6.19 | 108.29 |
| 008@1.0.0 | 1080 | 3.13 | 5.74 | 118.67 |
| 004@1.0.0 | 1080 | 3.03 | 5.63 | 126.21 |
| 076@1.0.0 | 1080 | 2.90 | 6.07 | 126.70 |
| 001@1.0.0 | 1080 | 2.86 | 5.99 | 130.80 |
| 030@1.0.0 | 1080 | 2.86 | 5.83 | 127.24 |
| 044@1.0.0 | 1080 | 2.78 | 5.73 | 111.10 |
| 090@1.0.0 | 1080 | 2.77 | 5.46 | 149.74 |
| 026@1.0.0 | 1080 | 2.71 | 5.32 | 173.22 |
| 084@1.0.0 | 1080 | 2.69 | 5.34 | 171.93 |
| 017@1.0.0 | 1080 | 2.65 | 4.95 | 176.87 |
| 016@1.0.0 | 1080 | 2.62 | 4.98 | 123.28 |
| 078@1.0.0 | 1080 | 2.58 | 5.57 | 113.10 |
| 045@1.0.0 | 1080 | 2.57 | 4.82 | 123.50 |
| 024@1.0.0 | 1080 | 2.53 | 5.14 | 162.60 |
| 083@1.0.0 | 1080 | 2.45 | 5.08 | 108.87 |
| 025@1.0.0 | 1080 | 2.42 | 5.10 | 98.14 |
| 027@1.0.0 | 1080 | 2.41 | 4.87 | 80.88 |
| 002@1.0.0 | 1080 | 2.21 | 4.36 | 140.04 |
| EFRuP@1.0.0 | 1080 | 1.83 | 4.98 | 14.48 |
| 091@1.0.0 | 1080 | 0.23 | 0.23 | 48.87 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 12/s | 3.4 | 2.4 | 0.6 | 2.3 | 6.6 |
| 18/s | 4.3 | 2.2 | 0.7 | 3.8 | 8.9 |
| 24/s | 6.4 | 2.4 | 0.8 | 12.4 | 17.3 |

```
TMS dataprep   │██████████████▊                         │ 6.40 ms
event-director │█████▌                                  │ 2.40 ms
typology-proc  │████████████████████████████▋           │ 12.40 ms
TADProc        │████████████████████████████████████████│ 17.30 ms
```

Stages sum to **38.5 ms** against a **114.6 ms** mean round trip — **66 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-02-valkey-nosave`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 12/s | 63.2 ms | 64.4 ms | +2 % · |
| 18/s | 65.5 ms | 73.5 ms | +12 % ❌ |
| 24/s | 80.7 ms | 114.6 ms | +42 % ❌ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-03-confirm/metrics.json`. Raw evidence in `evidence/`.*
