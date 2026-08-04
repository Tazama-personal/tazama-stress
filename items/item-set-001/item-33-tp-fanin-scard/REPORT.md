# item-33-tp-fanin-scard — TP: SCARD gate instead of decoding the whole set

> Open-loop rate sweep. Round trip = `evaluation.written_at − raw_history.pacs002.ingest_at`,
> both stamped by the same PostgreSQL clock. Gate: **mean round trip < 200 ms**
> **and completion ≥ 99.9 %**.

| | |
|---|---|
| **Qualified throughput** | **48 txn/s** (+0 vs item-31-lowrate-probe) |
| Lossless throughput | 48 txn/s |
| Overall completion | 100.0 % (3240/3240) |
| pacs002 rows before run | 307,919 |
| Valkey fan-in leaks | 0 |
| Postgres "too many clients" | 1 |

## Throughput vs latency

| rate | actual | submitted | completed | completion | mean | p50 | p95 | p99 | gate |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|:--|
| 24/s | 23.95 | 1080 | 1080 | 100.0 % | **32.9** | 30.2 | 42.8 | 62.6 | ✅ pass |
| 48/s | 47.93 | 2160 | 2160 | 100.0 % | **49.9** | 37.6 | 81.6 | 339.2 | ✅ pass |

```mermaid
xychart-beta
    title "Mean round trip vs arrival rate (gate 200 ms)"
    x-axis "arrival rate (txn/s)" ["24", "48"]
    y-axis "mean round trip (ms)" 0 --> 264
    line [32.9, 49.9]
    bar [200, 200]
```

*Line = measured mean. Flat bars = the 200 ms gate.*

## Per-service breakdown

Measured at **48 txn/s** (highest passing rate).

### CPU on core (10.10.80.32)

Host was **52.3 % busy** (47.7 % idle) during the load window, run queue 2 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
tp-1       │████████████████████████████████████████│ 41.60 ms
tms-1      │██████████▋                             │ 11.01 ms
ed-1       │████████▊                               │ 9.07 ms
nats-1     │████████▌                               │ 8.83 ms
valkey-1   │█████▌                                  │ 5.75 ms
tadp-1     │███▋                                    │ 3.81 ms
rule-007-1 │██▌                                     │ 2.55 ms
rule-020-1 │██▎                                     │ 2.37 ms
rule-010-1 │██▎                                     │ 2.34 ms
rule-076-1 │██▎                                     │ 2.32 ms
rule-048-1 │██▎                                     │ 2.33 ms
rule-011-1 │██▎                                     │ 2.31 ms
rule-008-1 │██▎                                     │ 2.28 ms
rule-021-1 │██▏                                     │ 2.25 ms
…          │                                        │ 52.79 ms in 28 more
```

Total across all containers: **151.6 CPU-ms per transaction**.

### CPU on postgres (10.10.80.34)

Host was **15.8 % busy** (84.2 % idle) during the load window, run queue 1 at end of stage.

CPU milliseconds consumed per transaction — this is the cost to *remove*, not a latency:

```
stack-postgres-1 │████████████████████████████████████████│ 51.43 ms
```

Total across all containers: **51.4 CPU-ms per transaction**.

### Per-rule processing time

`prcgTm` reported by each rule, averaged over 2160 transactions. Sum of means: **215.6 ms** of rule work per transaction, executed with a 33-way fan-out so it does not all land on the critical path.

```
048@1.0.0 │████████████████████████████████████████│ 9.62 ms
007@1.0.0 │███████████████████████████████████████▊│ 9.56 ms
021@1.0.0 │████████████████████████████████████▎   │ 8.72 ms
001@1.0.0 │██████████████████████████████████▍     │ 8.25 ms
026@1.0.0 │█████████████████████████████████▊      │ 8.11 ms
018@1.0.0 │█████████████████████████████████▎      │ 7.99 ms
024@1.0.0 │████████████████████████████████▊       │ 7.88 ms
020@1.0.0 │███████████████████████████████▌        │ 7.56 ms
054@1.0.0 │██████████████████████████████▏         │ 7.23 ms
004@1.0.0 │██████████████████████████████▏         │ 7.23 ms
063@1.0.0 │█████████████████████████████▎          │ 7.03 ms
006@1.0.0 │████████████████████████████▋           │ 6.88 ms
075@1.0.0 │████████████████████████████▌           │ 6.86 ms
027@1.0.0 │███████████████████████████▌            │ 6.62 ms
090@1.0.0 │███████████████████████████▌            │ 6.62 ms
…         │                                        │ 99.50 ms in 19 more
```

| rule | n | mean ms | p95 ms | max ms |
|---|---:|---:|---:|---:|
| 048@1.0.0 | 2160 | 9.62 | 9.69 | 714.84 |
| 007@1.0.0 | 2160 | 9.56 | 11.03 | 699.00 |
| 021@1.0.0 | 2160 | 8.72 | 9.88 | 698.78 |
| 001@1.0.0 | 2160 | 8.25 | 8.68 | 731.85 |
| 026@1.0.0 | 2160 | 8.11 | 8.92 | 666.77 |
| 018@1.0.0 | 2160 | 7.99 | 9.24 | 736.92 |
| 024@1.0.0 | 2160 | 7.88 | 9.15 | 728.01 |
| 020@1.0.0 | 2160 | 7.56 | 9.65 | 687.95 |
| 054@1.0.0 | 2160 | 7.23 | 9.11 | 605.21 |
| 004@1.0.0 | 2160 | 7.23 | 8.83 | 554.99 |
| 063@1.0.0 | 2160 | 7.03 | 9.01 | 610.44 |
| 006@1.0.0 | 2160 | 6.88 | 9.18 | 669.21 |
| 075@1.0.0 | 2160 | 6.86 | 8.52 | 570.95 |
| 027@1.0.0 | 2160 | 6.62 | 7.65 | 617.28 |
| 090@1.0.0 | 2160 | 6.62 | 7.63 | 630.89 |
| 010@1.0.0 | 2160 | 6.61 | 7.70 | 545.38 |
| 044@1.0.0 | 2160 | 6.54 | 6.91 | 721.12 |
| 025@1.0.0 | 2160 | 6.43 | 7.45 | 595.87 |
| 076@1.0.0 | 2160 | 6.37 | 7.02 | 637.70 |
| 074@1.0.0 | 2160 | 6.22 | 8.80 | 424.56 |
| 030@1.0.0 | 2160 | 6.04 | 6.74 | 494.94 |
| 002@1.0.0 | 2160 | 6.03 | 6.42 | 627.57 |
| 011@1.0.0 | 2160 | 5.76 | 7.59 | 691.11 |
| 016@1.0.0 | 2160 | 5.69 | 7.01 | 543.09 |
| 003@1.0.0 | 2160 | 5.61 | 8.54 | 375.46 |
| 083@1.0.0 | 2160 | 5.53 | 5.88 | 636.20 |
| 017@1.0.0 | 2160 | 5.42 | 7.10 | 590.02 |
| 028@1.0.0 | 2160 | 5.41 | 6.30 | 599.83 |
| 045@1.0.0 | 2160 | 5.37 | 6.98 | 622.12 |
| 078@1.0.0 | 2160 | 5.25 | 6.16 | 600.69 |
| 008@1.0.0 | 2160 | 4.66 | 6.96 | 477.70 |
| 084@1.0.0 | 2160 | 4.25 | 6.11 | 379.86 |
| EFRuP@1.0.0 | 2160 | 2.16 | 5.31 | 40.99 |
| 091@1.0.0 | 2160 | 0.17 | 0.29 | 2.11 |

## Pipeline stage timings

Self-reported `prcgTm` per stage, p95 unless noted.

| rate | dataprep (TMS) | event-director | typology p50 | typology p95 | TADProc |
|---:|---:|---:|---:|---:|---:|
| 24/s | 4.4 | 0.5 | 2.0 | 3.8 | 4.1 |
| 48/s | 10.4 | 0.6 | 2.0 | 5.2 | 11.8 |

```
TMS dataprep   │███████████████████████████████████▎    │ 10.40 ms
event-director │██                                      │ 0.60 ms
typology-proc  │█████████████████▋                      │ 5.20 ms
TADProc        │████████████████████████████████████████│ 11.80 ms
```

Stages sum to **28.0 ms** against a **49.9 ms** mean round trip — **44 % unattributed** (queueing, NATS transit, and the rule fan-out, which is not a stage).

## Against `item-31-lowrate-probe`

| rate | before mean | after mean | change |
|---:|---:|---:|---:|
| 24/s | 33.4 ms | 32.9 ms | -1 % · |
| 48/s | 50.5 ms | 49.9 ms | -1 % · |

## Verdict

<!-- Fill in: what changed, what it bought, whether it is kept, and what it rules out. -->

---

*Generated by `_lib/report-md.js` from `item-33-tp-fanin-scard/metrics.json`. Raw evidence in `evidence/`.*
