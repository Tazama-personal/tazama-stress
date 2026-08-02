# item-35-stock-tp-at-60 — STOCK TP baseline at 48/60 (A/B control)

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **48 txn/s** (+0 vs item-31-lowrate-probe) |
| Lossless throughput | 48 txn/s |
| Overall completion | 87.4 % (4248/4860) |
| pacs002 rows before run | 323,059 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 629 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 48/s | 47.90 | 2160 | 2160 | 100.0 % | **57.9** | 37.3 | 128.2 | 525.1 | ✅ pass |
| 60/s | 59.91 | 2700 | 2088 | 77.3 % | **41.2** | 36.5 | 72.3 | 106.2 | ❌ fail |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["48", "60"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [57.9, 41.2]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **48 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **56.2 % busy** (43.8 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 52.89 ms
ed-1       │██████▊                                 │ 9.00 ms
tms-1      │██████▌                                 │ 8.66 ms
nats-1     │██████▍                                 │ 8.37 ms
valkey-1   │████▎                                   │ 5.57 ms
tadp-1     │██▋                                     │ 3.54 ms
rule-020-1 │██▎                                     │ 2.97 ms
rule-021-1 │██▎                                     │ 2.97 ms
rule-048-1 │██▎                                     │ 2.97 ms
rule-075-1 │██▎                                     │ 2.96 ms
rule-018-1 │██▏                                     │ 2.89 ms
rule-054-1 │██▏                                     │ 2.87 ms
rule-063-1 │██▏                                     │ 2.81 ms
rule-003-1 │██▏                                     │ 2.80 ms
…          │                                        │ 54.56 ms in 28 more
```

Total across all containers: **165.8 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **13.8 % busy** (86.2 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 43.70 ms
```

Total across all containers: **43.7 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2160 transactions. Sum of means: **148.8 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
007@1.0.0 │████████████████████████████████████████│ 7.51 ms
020@1.0.0 │█████████████████████████████▋          │ 5.57 ms
026@1.0.0 │████████████████████████████▋           │ 5.38 ms
003@1.0.0 │████████████████████████████▎           │ 5.31 ms
048@1.0.0 │████████████████████████████▎           │ 5.30 ms
054@1.0.0 │███████████████████████████▊            │ 5.21 ms
075@1.0.0 │███████████████████████████▌            │ 5.17 ms
004@1.0.0 │███████████████████████████▌            │ 5.16 ms
024@1.0.0 │███████████████████████████▎            │ 5.13 ms
018@1.0.0 │███████████████████████████▏            │ 5.09 ms
063@1.0.0 │███████████████████████████             │ 5.07 ms
021@1.0.0 │██████████████████████████▉             │ 5.05 ms
074@1.0.0 │██████████████████████████▋             │ 5.00 ms
006@1.0.0 │██████████████████████████▎             │ 4.94 ms
001@1.0.0 │████████████████████████▏               │ 4.53 ms
…         │                                        │ 69.42 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 007@1.0.0 | 2160 | 7.51 | 10.54 | 376.28 |
| 020@1.0.0 | 2160 | 5.57 | 8.99 | 335.69 |
| 026@1.0.0 | 2160 | 5.38 | 8.76 | 236.74 |
| 003@1.0.0 | 2160 | 5.31 | 9.01 | 298.85 |
| 048@1.0.0 | 2160 | 5.30 | 9.00 | 191.33 |
| 054@1.0.0 | 2160 | 5.21 | 8.47 | 324.23 |
| 075@1.0.0 | 2160 | 5.17 | 7.86 | 328.97 |
| 004@1.0.0 | 2160 | 5.16 | 8.42 | 282.50 |
| 024@1.0.0 | 2160 | 5.13 | 8.16 | 330.17 |
| 018@1.0.0 | 2160 | 5.09 | 8.95 | 209.41 |
| 063@1.0.0 | 2160 | 5.07 | 8.35 | 273.93 |
| 021@1.0.0 | 2160 | 5.05 | 9.16 | 112.18 |
| 074@1.0.0 | 2160 | 5.00 | 8.03 | 293.31 |
| 006@1.0.0 | 2160 | 4.94 | 7.75 | 311.80 |
| 001@1.0.0 | 2160 | 4.53 | 8.00 | 112.77 |
| 090@1.0.0 | 2160 | 4.52 | 7.55 | 271.56 |
| 027@1.0.0 | 2160 | 4.48 | 7.32 | 277.31 |
| 010@1.0.0 | 2160 | 4.29 | 6.83 | 283.10 |
| 017@1.0.0 | 2160 | 4.28 | 6.66 | 280.81 |
| 011@1.0.0 | 2160 | 4.16 | 6.70 | 283.31 |
| 025@1.0.0 | 2160 | 4.04 | 6.94 | 208.44 |
| 016@1.0.0 | 2160 | 4.02 | 7.23 | 262.64 |
| 008@1.0.0 | 2160 | 3.96 | 6.82 | 281.65 |
| 030@1.0.0 | 2160 | 3.92 | 6.23 | 281.88 |
| 045@1.0.0 | 2160 | 3.83 | 6.26 | 244.27 |
| 044@1.0.0 | 2160 | 3.79 | 6.51 | 212.32 |
| 002@1.0.0 | 2160 | 3.76 | 6.75 | 253.31 |
| 083@1.0.0 | 2160 | 3.75 | 5.70 | 331.69 |
| 076@1.0.0 | 2160 | 3.75 | 6.29 | 231.27 |
| 084@1.0.0 | 2160 | 3.51 | 6.08 | 280.17 |
| 028@1.0.0 | 2160 | 3.43 | 5.94 | 216.57 |
| 078@1.0.0 | 2160 | 3.40 | 5.78 | 323.25 |
| EFRuP@1.0.0 | 2160 | 2.36 | 6.10 | 32.95 |
| 091@1.0.0 | 2160 | 0.18 | 0.31 | 14.73 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 48/s | 9.2 | 0.5 | 1.9 | 9.5 | 12.8 |
| 60/s | 12.7 | 0.4 | 1.5 | 4.6 | 9.6 |

```
TMS dataprep   │████████████████████████████▊           │ 9.20 ms
event-director │█▋                                      │ 0.50 ms
typology-proc  │█████████████████████████████▊          │ 9.50 ms
TADProc        │████████████████████████████████████████│ 12.80 ms
```

Stages sum to **32.0 ms** against a **57.9 ms** mean round trip — **45 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-31-lowrate-probe`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 48/s | 50.5 ms | 57.9 ms | +15 % ❌ |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-35-stock-tp-at-60/metrics.json`. Raw evidence in `evidence/`.*
