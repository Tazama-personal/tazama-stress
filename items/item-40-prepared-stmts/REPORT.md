# item-40-prepared-stmts — named prepared statements on 33 rules (pool bound + TP perf)

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **0 txn/s** (-96 vs item-38-pool-bound-ceiling) |
| Lossless throughput | 108 txn/s |
| Overall completion | 96.1 % (12450/12960) |
| pacs002 rows before run | 394,909 |
| Valkey fan-in leaks | 533 |
| Postgres "too many clients" | 0 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 84/s | 83.84 | 3780 | 3270 | 86.5 % | **150.1** | 47.5 | 891.2 | 1706.7 | ❌ fail |
| 96/s | 95.84 | 4320 | 4320 | 100.0 % | **216.2** | 100.7 | 954.0 | 2020.9 | ❌ fail |
| 108/s | 107.81 | 4860 | 4860 | 100.0 % | **335.0** | 197.3 | 967.4 | 1172.3 | ❌ fail |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["84", "96", "108"]
    y-axis "mean round trip (ms)" 0 --> 369
    line [150.1, 216.2, 335.0]
    bar [200, 200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **84 txn/s** (no rate passed; lowest rate shown).

### CPU on core (10.10.80.32)

Host was **72.7 % busy** (27.3 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 28.75 ms
tms-1      │████████████▎                           │ 8.77 ms
ed-1       │███████████                             │ 7.87 ms
nats-1     │█████████▎                              │ 6.64 ms
valkey-1   │█████                                   │ 3.57 ms
tadp-1     │████                                    │ 2.87 ms
rule-007-1 │███▋                                    │ 2.65 ms
rule-011-1 │███▋                                    │ 2.65 ms
rule-048-1 │███▋                                    │ 2.64 ms
rule-020-1 │███▋                                    │ 2.58 ms
rule-075-1 │███▌                                    │ 2.56 ms
rule-010-1 │███▌                                    │ 2.55 ms
rule-054-1 │███▌                                    │ 2.55 ms
rule-063-1 │███▌                                    │ 2.55 ms
…          │                                        │ 55.39 ms in 26 more
```

Total across all containers: **134.6 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **14.6 % busy** (85.4 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 28.36 ms
```

Total across all containers: **28.4 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 3270 transactions. Sum of means: **153.3 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
002@1.0.0 │████████████████████████████████████████│ 7.97 ms
007@1.0.0 │████████████████████████████████████▊   │ 7.34 ms
090@1.0.0 │███████████████████████████████▍        │ 6.25 ms
021@1.0.0 │███████████████████████████▌            │ 5.48 ms
020@1.0.0 │███████████████████████████▌            │ 5.48 ms
006@1.0.0 │██████████████████████████▉             │ 5.35 ms
048@1.0.0 │██████████████████████████              │ 5.18 ms
054@1.0.0 │█████████████████████████▍              │ 5.06 ms
016@1.0.0 │█████████████████████████▎              │ 5.04 ms
075@1.0.0 │█████████████████████████               │ 4.98 ms
074@1.0.0 │████████████████████████▉               │ 4.97 ms
018@1.0.0 │██████████████████████▉                 │ 4.56 ms
004@1.0.0 │██████████████████████▌                 │ 4.49 ms
063@1.0.0 │██████████████████████▍                 │ 4.45 ms
001@1.0.0 │██████████████████████▏                 │ 4.42 ms
…         │                                        │ 72.23 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 002@1.0.0 | 3270 | 7.97 | 9.76 | 475.99 |
| 007@1.0.0 | 3270 | 7.34 | 14.12 | 458.26 |
| 090@1.0.0 | 3270 | 6.25 | 8.87 | 397.99 |
| 021@1.0.0 | 3270 | 5.48 | 11.44 | 286.71 |
| 020@1.0.0 | 3270 | 5.48 | 10.92 | 297.17 |
| 006@1.0.0 | 3270 | 5.35 | 10.02 | 218.38 |
| 048@1.0.0 | 3270 | 5.18 | 9.96 | 329.80 |
| 054@1.0.0 | 3270 | 5.06 | 10.08 | 323.39 |
| 016@1.0.0 | 3270 | 5.04 | 8.66 | 453.43 |
| 075@1.0.0 | 3270 | 4.98 | 10.10 | 274.14 |
| 074@1.0.0 | 3270 | 4.97 | 9.90 | 240.19 |
| 018@1.0.0 | 3270 | 4.56 | 9.62 | 284.10 |
| 004@1.0.0 | 3270 | 4.49 | 8.54 | 324.07 |
| 063@1.0.0 | 3270 | 4.45 | 10.11 | 208.10 |
| 001@1.0.0 | 3270 | 4.42 | 9.22 | 308.96 |
| 011@1.0.0 | 3270 | 4.40 | 9.60 | 305.90 |
| 026@1.0.0 | 3270 | 4.37 | 8.56 | 286.92 |
| 003@1.0.0 | 3270 | 4.36 | 9.36 | 306.35 |
| 010@1.0.0 | 3270 | 4.30 | 7.70 | 284.61 |
| 044@1.0.0 | 3270 | 4.29 | 8.72 | 272.55 |
| 008@1.0.0 | 3270 | 4.21 | 10.35 | 254.21 |
| 024@1.0.0 | 3270 | 4.20 | 8.30 | 229.85 |
| 030@1.0.0 | 3270 | 4.18 | 7.95 | 319.08 |
| 045@1.0.0 | 3270 | 4.10 | 7.66 | 313.02 |
| 017@1.0.0 | 3270 | 4.10 | 8.39 | 273.18 |
| 076@1.0.0 | 3270 | 4.06 | 8.44 | 262.71 |
| 028@1.0.0 | 3270 | 4.02 | 8.52 | 283.77 |
| 025@1.0.0 | 3270 | 4.02 | 9.14 | 323.11 |
| 027@1.0.0 | 3270 | 3.98 | 8.04 | 342.90 |
| 078@1.0.0 | 3270 | 3.70 | 7.39 | 291.06 |
| 083@1.0.0 | 3270 | 3.58 | 7.48 | 238.55 |
| 084@1.0.0 | 3270 | 3.15 | 7.03 | 256.11 |
| EFRuP@1.0.0 | 3270 | 3.04 | 10.14 | 49.33 |
| 091@1.0.0 | 3270 | 0.16 | 0.32 | 4.98 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 84/s | 18.7 | 0.4 | 1.6 | 35.5 | 19.2 |
| 96/s | 19.7 | 0.5 | 3.4 | 46.3 | 25.8 |
| 108/s | 38.3 | 0.5 | 2.8 | 45.3 | 31.4 |

```
TMS dataprep   │█████████████████████▏                  │ 18.70 ms
event-director │▌                                       │ 0.40 ms
typology-proc  │████████████████████████████████████████│ 35.50 ms
TADProc        │█████████████████████▋                  │ 19.20 ms
```

Stages sum to **73.8 ms** against a **150.1 ms** mean round trip — **51 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-38-pool-bound-ceiling`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 84/s | 52.9 ms | 150.1 ms | +184 % ❌ |
| 96/s | 114.3 ms | 216.2 ms | +89 % ❌ |
| 108/s | 5430.9 ms | 335.0 ms | -94 % ✅ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-40-prepared-stmts/metrics.json`. Raw evidence in `evidence/`.*
