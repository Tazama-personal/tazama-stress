# item-09 — Max TPS search (no config change)

**Change applied:** none. This item exists to find the ceiling of the configuration
that items 01–08 produced, by sweeping arrival rates from 48 to 108 txn/s.

**SLA used:** average (mean) round trip < 200 ms with ≥ 99.9 % completion, per the
stated requirement. Percentiles are reported alongside because a passing mean can hide
a tail, and on this pipeline it does.

## Result

| rate | completion | RT **mean** | RT p50 | RT p95 | RT p99 | typology p95 |
|---|---|---|---|---|---|---|
| 48/s  | 100 % | **45.7** ✓ | 33.9 | 80.8 | 360.5 | 7.3 |
| 60/s  | 100 % | **63.5** ✓ | 49.5 | 127.5 | 389.5 | 10.8 |
| 72/s  | 100 % | **96.5** ✓ | 46.4 | 350.9 | 1 213.6 | 21.9 |
| **84/s** | **100 %** | **118.1** ✓ | 72.5 | 489.5 | 688.3 | 22.7 |
| 96/s  | 100 % | 382.1 ✗ | 143.4 | 1 347.4 | 2 159.4 | 42.1 |
| 108/s | 100 % | 383.0 ✗ | 128.5 | 1 455.0 | 1 692.2 | 40.3 |

**Max TPS at the SLA: 84 txn/s** (mean 118.1 ms). The knee sits between 84 and 96.

**Lossless to 108 txn/s** — 100 % completion at every rate, **zero** fan-in leaks and
**zero** `too many clients` errors across 14 040 transactions. Ingest stayed at
6–10 ms p50 throughout with no HTTP errors, so the load generator was never the limit.

## The answer depends on which statistic you hold to 200 ms

| gate | max TPS |
|---|---|
| **mean < 200 ms** (stated SLA) | **84 txn/s** |
| p95 < 200 ms | **60 txn/s** |
| p99 < 200 ms | **~30 txn/s** |

At 84 txn/s the mean is 118 ms but p95 is 490 ms and p99 is 688 ms — one transaction in
twenty takes about half a second. For fraud interdiction that tail may matter more than
the average, so the honest headline is **84 txn/s on average, 60 txn/s if 95 % of
transactions must clear 200 ms**.

## Caveat

This was measured at roughly 60 000 accumulated transactions of history. Rule cost is
sensitive to history volume (see item-04), and the generator creates a fresh random
debtor per transaction, so history-scanning rules take their cheapest path. A run with
`--hot-accounts` would be slower and is the closer analogue to production.
