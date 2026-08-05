# item-13-climb — push past the choke: 60 and 72 txn/s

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

## Per-service milliseconds @ 60 txn/s

Round trip mean **6924.1 ms**, completion **53.7 %**, compared against `item-12-choke` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| 33 rules (busiest: rule-010) | 14 % | █░░░░░░░░░ of 33 cores | — | | 130.15 |
| PostgreSQL | — |   | — | | 53.70 |
| event-director | 30 % | ███░░░░░░░ of 4 cores | 3.1 | | 38.95 |
| NATS | 3 % | ░░░░░░░░░░ of 16 cores | — | | 13.38 |
| Valkey | 22 % | ██░░░░░░░░ of 1 core | — | | 7.10 |
| event-flow | 11 % | █░░░░░░░░░ of 1 core | — | | 3.70 |
| hasura | — |   | — | | 0.41 |
| postgres | — |   | — | | 0.38 |

Core host **79.5 % busy**, run queue **2**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **139.3 messages in / 135.4 out per transaction**, **912.2 KB in / 889.1 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 60/s | 72/s |
|---|---:|---:|---:|
| typology-proc | 8 cores | — | 44 % |
| event-director | 4 cores | 30 % | 31 % |
| TMS | 2 cores | — | 24 % |
| busiest rule | 1 core | 14 % | 21 % |
| Valkey **(single-threaded)** | 1 core | 22 % | 20 % |
| TADProc | 4 cores | — | 19 % |
| event-flow | 1 core | 11 % | 13 % |
| NATS | 16 cores | 3 % | 3 % |
| *core host overall* | 16 cores | 79.5 % | 86.3 % |

| | 60/s | 72/s |
|---|---:|---:|
| round trip mean | 6924 ms | 9754 ms |
| completion | 53.7 % | 25.0 % |
| SLA | ❌ | ❌ |

**No rate met the SLA.**

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **0 txn/s** |
| Lossless throughput | 0 txn/s |
| Overall completion | 38.1 % (4521/11880) |
| pacs002 rows before run | 546,081 |
| Valkey fan-in leaks | 12876 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 60/s | 59.77 | 5400 | 2901 | 53.7 % | **6924.1** | 7580.2 | 13179.3 | 13671.1 | ❌ fail |
| 72/s | 71.87 | 6480 | 1620 | 25.0 % | **9754.3** | 9040.9 | 14626.2 | 21886.3 | ❌ fail |

## Per-service breakdown

Measured at **60 txn/s** (no rate passed; lowest rate shown).

### CPU on core (10.10.80.32)

Host was **79.5 % busy** (20.5 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
ed-1       │████████████████████████████████████████│ 38.95 ms
nats-1     │█████████████▊                          │ 13.38 ms
valkey-1   │███████▎                                │ 7.10 ms
rule-010-1 │████▌                                   │ 4.36 ms
rule-007-1 │████▌                                   │ 4.34 ms
rule-011-1 │████▍                                   │ 4.32 ms
rule-020-1 │████▍                                   │ 4.29 ms
rule-048-1 │████▍                                   │ 4.28 ms
rule-063-1 │████▍                                   │ 4.27 ms
rule-075-1 │████▍                                   │ 4.21 ms
rule-054-1 │████▎                                   │ 4.17 ms
rule-021-1 │████▏                                   │ 4.06 ms
rule-026-1 │████▏                                   │ 3.96 ms
rule-006-1 │████                                    │ 3.95 ms
…          │                                        │ 88.43 ms in 25 more
```

Total across all containers: **194.1 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **12.3 % busy** (87.7 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 53.70 ms
```

Total across all containers: **53.7 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2901 transactions. Sum of means: **140.4 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 6.69 ms
020@1.0.0 │███████████████████████████████▊        │ 5.30 ms
048@1.0.0 │██████████████████████████████          │ 5.01 ms
063@1.0.0 │█████████████████████████████▉          │ 4.99 ms
054@1.0.0 │█████████████████████████████▋          │ 4.96 ms
074@1.0.0 │█████████████████████████████▎          │ 4.89 ms
006@1.0.0 │████████████████████████████▊           │ 4.81 ms
021@1.0.0 │████████████████████████████▌           │ 4.77 ms
075@1.0.0 │████████████████████████████▏           │ 4.71 ms
018@1.0.0 │███████████████████████████▉            │ 4.67 ms
008@1.0.0 │██████████████████████████▋             │ 4.45 ms
010@1.0.0 │██████████████████████████▍             │ 4.41 ms
011@1.0.0 │██████████████████████████▏             │ 4.38 ms
003@1.0.0 │████████████████████████                │ 4.02 ms
016@1.0.0 │███████████████████████▊                │ 3.98 ms
…         │                                        │ 68.33 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2901 | 6.69 | 15.30 | 174.05 |
| 020@1.0.0 | 2901 | 5.30 | 12.20 | 148.74 |
| 048@1.0.0 | 2901 | 5.01 | 12.12 | 150.73 |
| 063@1.0.0 | 2901 | 4.99 | 12.52 | 134.79 |
| 054@1.0.0 | 2901 | 4.96 | 12.60 | 166.47 |
| 074@1.0.0 | 2901 | 4.89 | 11.69 | 142.14 |
| 006@1.0.0 | 2901 | 4.81 | 11.72 | 127.26 |
| 021@1.0.0 | 2901 | 4.77 | 11.04 | 109.92 |
| 075@1.0.0 | 2901 | 4.71 | 11.61 | 104.47 |
| 018@1.0.0 | 2901 | 4.67 | 11.97 | 152.65 |
| 008@1.0.0 | 2901 | 4.45 | 11.95 | 138.31 |
| 010@1.0.0 | 2901 | 4.41 | 11.56 | 134.09 |
| 011@1.0.0 | 2901 | 4.38 | 11.63 | 136.78 |
| 003@1.0.0 | 2901 | 4.02 | 10.19 | 114.28 |
| 016@1.0.0 | 2901 | 3.98 | 10.99 | 202.27 |
| EFRuP@1.0.0 | 2901 | 3.95 | 12.16 | 35.97 |
| 076@1.0.0 | 2901 | 3.92 | 10.64 | 145.12 |
| 004@1.0.0 | 2901 | 3.92 | 10.77 | 80.41 |
| 026@1.0.0 | 2901 | 3.92 | 11.68 | 99.02 |
| 025@1.0.0 | 2901 | 3.90 | 11.56 | 164.50 |
| 028@1.0.0 | 2901 | 3.89 | 11.15 | 203.45 |
| 001@1.0.0 | 2901 | 3.88 | 10.53 | 101.35 |
| 017@1.0.0 | 2901 | 3.87 | 10.84 | 128.90 |
| 078@1.0.0 | 2901 | 3.82 | 10.88 | 142.03 |
| 030@1.0.0 | 2901 | 3.79 | 11.15 | 105.41 |
| 090@1.0.0 | 2901 | 3.76 | 11.15 | 129.24 |
| 044@1.0.0 | 2901 | 3.72 | 10.25 | 90.99 |
| 045@1.0.0 | 2901 | 3.70 | 10.88 | 92.07 |
| 083@1.0.0 | 2901 | 3.67 | 10.10 | 225.93 |
| 027@1.0.0 | 2901 | 3.67 | 9.54 | 169.27 |
| 024@1.0.0 | 2901 | 3.62 | 11.22 | 100.65 |
| 002@1.0.0 | 2901 | 3.60 | 10.14 | 191.05 |
| 084@1.0.0 | 2901 | 3.56 | 10.68 | 111.98 |
| 091@1.0.0 | 2901 | 0.16 | 0.27 | 22.53 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 60/s | 19.7 | 3.1 | 8.0 | 136.8 | 121.1 |
| 72/s | 23.3 | 2.7 | 7.0 | 50.0 | 111.9 |

```
TMS dataprep   │█████▊                                  │ 19.70 ms
event-director │▉                                       │ 3.10 ms
typology-proc  │████████████████████████████████████████│ 136.80 ms
TADProc        │███████████████████████████████████▍    │ 121.10 ms
```

Stages sum to **280.7 ms** against a **6924.1 ms** mean round trip — **96 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

> ⚠ Above ~70 % unattributed with nothing saturated, the cost is usually in-process work no stage timer covers. That signature is how the APM agent was found.

## Against `item-12-choke`

No overlapping rate stages, so no like-for-like latency comparison is possible.

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-set-002/item-13-climb/metrics.json`. Raw evidence in `evidence/`.*
