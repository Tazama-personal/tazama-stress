# item-11 — Final config, and how reproducible the ceiling actually is

**Change applied:** reverted `LOCAL_CACHE_ENABLED` to `false` on ED/TADP/EF (item-10's
change did not help), returning the stack to the item-09 configuration, which is the
best-measured one.

## Result

| rate | completion | RT mean | RT p50 | RT p95 | RT p99 |
|---|---|---|---|---|---|
| 60/s | 100 % | 668.4 ✗ | 170.1 | 2 015 | 2 319 |
| **72/s** | **100 %** | **113.2** ✓ | 48.2 | 693 | 1 103 |
| 84/s | 100 % | 2 444.8 ✗ | 2 628 | 4 339 | 5 065 |
| 90/s | 100 % | 11 368 ✗ | 10 752 | 22 468 | 24 901 |

**60 txn/s failed while 72 txn/s passed.** That is impossible as a real capacity effect,
so it is measurement variance — and it is the most important finding in this item.

## Run-to-run variance near the knee is large

Same nominal rate, three separate sweeps:

| rate | item-09 | item-10 | item-11 | verdict |
|---|---|---|---|---|
| 72/s | **96.5** ✓ | 213.4 ✗ | **113.2** ✓ | passes 2 of 3 |
| 84/s | **118.1** ✓ | 6 612 ✗ | 2 444.8 ✗ | passes 1 of 3 |

Close to saturation the system is bimodal: it either keeps up (mean ~100 ms) or tips into
backlog and runs away to seconds. A single 30-second sample near the knee cannot
distinguish those, which is why 30 s × 1 run is adequate for *finding* a knee but **not**
for *certifying* a production rate.

Contributing factors, in order of likely weight:

1. **Proximity to CPU saturation** — host .32 measured 14 % idle with a run queue of 75 at
   96 txn/s. Just below saturation, small scheduling differences decide whether the
   pipeline drains or accumulates.
2. **Growing data volume** — `pacs002` went from ~60 k rows at item-09 to ~75 k by
   item-11. Rule cost is stable (143–163 ms total, top rule 6.0 ms), so this is now a
   second-order effect, but it biases later runs downward.
3. **30-second samples** with a 60 s drain are short relative to how long a backlog takes
   to clear.

## Honest numbers for this hardware

| claim | rate | confidence |
|---|---|---|
| Reproducibly meets avg < 200 ms | **72 txn/s** | passed 2 of 3 runs |
| Best observed at avg < 200 ms | **84 txn/s** | observed once |
| p95 < 200 ms | **~60 txn/s** | from item-09 |
| 100 % completion, latency aside | **108 txn/s** | consistent, zero leaks/errors |

**Recommendation: quote 72 txn/s** as the defensible figure for this hardware and treat 84
as the optimistic edge. To certify a production number, run 3 × 5-minute sweeps at 60, 72
and 84 txn/s at a fixed data volume and take the worst case.

## Final configuration in place

| setting | value |
|---|---|
| TP `MAX_CPU` | 8 |
| ED / TADP `MAX_CPU` | 4 |
| TMS `MAX_CPU` | 2 (image `3.0.0-optimized`) |
| NATS command | `["-m","8222"]` (was `-DVV`) |
| `max_connections` | 600 |
| `shared_buffers` | 4 GB |
| TP `LOCAL_CACHE_ENABLED` | **true** |
| ED / TADP / EF `LOCAL_CACHE_ENABLED` | false (item-10 showed no benefit) |
| `APM_ACTIVE` | **false everywhere on the transaction path** |
| pacs008 expression indexes | present (rules 074/075) |
| `NODE_ENV` | `dev` — deliberately unchanged; logging is already no-op via the `LOG_LEVEL='info'` quoting quirk |
