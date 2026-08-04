# item-08 — Turn APM off on the transaction hot path

**Change applied:** `APM_ACTIVE=true → false` on `typology-processor`,
`event-director`, `event-adjudicator` (TADProc), `event-flow` and `admin-service`,
then recreate all five. (TMS and all 33 rule processors were already `false`.)

**Why:** at a sustained 24 txn/s the full per-stage breakdown showed **78 % of the
round trip was unattributed** — time in no measured stage — while nothing was
resource-saturated:

```
ROUND TRIP mean       971.5 ms
  dataprep (TMS)        2.8 ms
  eventDirector         0.5 ms
  sum of 34 rules     120.1 ms   (parallel across 33 containers)
  typology            202.7 ms
  tadp                  6.4 ms
  accounted (serial)  212.4 ms
  UNATTRIBUTED        759.1 ms   <-- pure queueing / in-process wait
```

Resource state at that moment: host .32 **58 % idle**, host .34 **93 % idle**,
Postgres 83 % of one core with only 75–98 of 600 connections, TP at 220–239 % of its
800 % cap, ED at 68–95 % of 400 %. Valkey ruled out — 1 965 keys, 2.59 MB, 0–1 ms
latency. **Nothing was full, so the limit was not a resource but in-process work the
`prcgTm` stamps do not measure.**

APM fits that shape exactly:

- TP handles **34 messages per transaction**, and its span names interpolate rule IDs,
  typology configs **and transaction IDs** — so span-name cardinality is unbounded and
  roughly **816 unique spans/sec** were being created, serialized and shipped at 24 txn/s.
- `transactionSampleRate` is never overridden, so sampling was **100 %**.
- The APM host `.41` was never resized: 6 vCPU, 7 GiB, with only **348 MB free**.
- Upstream measures APM at **20–30 % overhead**, and its own sizing tables show
  ELK on→off worth **1.7–2.3× throughput**.
- The wrapper makes this genuinely free when disabled: with `APM_ACTIVE=false`,
  `startTransaction`/`startSpan` become `() => null` no-ops and the agent never loads.

**Trade-off:** no distributed traces while off. That is the documented upstream
practice — run throughput tests with APM off, then a separate low-rate run with it on
when you want span waterfalls. The `prcgTm` per-stage timings keep working either way,
so per-stage attribution is not lost.

**Expected effect:** the unattributed 759 ms should shrink sharply, lifting max TPS at
the SLA.

## Result — this was the dominant cost

| rate | completion | RT **mean** | RT p50 | RT p95 | RT p99 | typology p95 |
|---|---|---|---|---|---|---|
| 12/s | 100 % | **36.3** ✓ | 33.7 | 52.9 | 98.2 | 5.3 |
| 18/s | 100 % | **29.9** ✓ | 28.7 | 37.7 | 53.2 | 3.2 |
| 24/s | 100 % | **34.9** ✓ | 30.5 | 45.2 | 157.6 | 4.2 |
| 30/s | 100 % | **37.7** ✓ | 30.6 | 65.7 | 200.5 | 4.2 |
| 36/s | 100 % | **43.3** ✓ | 31.2 | 83.3 | 348.4 | 4.8 |
| 42/s | 100 % | **45.2** ✓ | 32.0 | 77.0 | 351.2 | 6.7 |
| 48/s | 100 % | **73.6** ✓ | 39.0 | 177.3 | 862.3 | 17.2 |

**Every rate tested passes the SLA, so 48 txn/s is not the ceiling — it is just the
highest rate this sweep tried.**

At the matched rate of 24 txn/s the round trip fell from **971.5 ms to 34.9 ms — 28×** —
and the unattributed queueing that motivated this item is gone. Completion stayed at
100 % throughout, with zero fan-in leaks and zero connection errors.

Even the *stricter* p95 < 200 ms gate is met at every rate up to 48 txn/s (177.3 ms),
so this is not a case of a good average hiding a bad tail. p99 does start to stretch
(862 ms at 48 txn/s), which is the first sign of the next constraint.
