# item-06 — Enable the Typology Processor's local config cache

**Change applied:** `LOCAL_CACHE_ENABLED=false → true` (with `LOCAL_CACHETTL=300`)
on `typology-processor`, then recreate `tp`.

**Why:** with item-04's indexes in place, rule cost fell back to ~110–122 ms per
transaction, yet typology cost kept climbing monotonically — so TP, not the rules,
is now the sole constraint:

| 15-min bucket | Σ 34 rules | typology | data prep |
|---|---|---|---|
| 12:30 | 131.2 | **5.0** | 3.2 |
| 13:00 | 245.7 | **1 073.7** | 3.7 |
| 13:15 | 799.0 *(pre-index)* | 2 067.5 | 6.9 |
| 13:30 | **108.8** *(post-index)* | 2 267.0 | 3.6 |
| 13:45 | **122.1** | **2 454.8** | 4.0 |

`frms-coe-lib`'s `configurationBuilder` only creates a NodeCache when
`localCacheEnabled` is true:

```ts
manager.nodeCache = cacheConfig?.localCacheEnabled ? new NodeCache() : undefined;
```

and `getTypologyConfig` reads/writes it only `if (manager.nodeCache)`. With the flag
false, **every rule-result message TP handles issues a live
`SELECT configuration FROM typology …`** — and TP handles 34 messages per transaction.
At 24 txn/s that is roughly **800 uncached config SELECTs per second** for a value that
never changes between deployments.

TP's own startup pre-warm (`loadAllTypologyConfigs`) writes into that same absent
cache, so it is currently a pure no-op that just burns N serial queries at boot.

**Note on why TP wasn't fixed by adding workers:** TP sat at 236–296 % CPU against an
800 % cap (`MAX_CPU=8`) — it was never CPU-saturated. Its per-transaction latency is
dominated by 34 sequential Valkey round trips plus this Postgres SELECT, i.e. I/O wait,
which more workers do not shorten. That is why item-01 (2→8 workers) helped when TP was
CPU-bound, and why items 03/05 (ED/TADP workers) could not help here.

**Expected effect:** removes ~34 database round trips per transaction from the critical
path, which should cut typology latency sharply and lift the qualified rate.

**Caveat:** the typology figures above are partly inflated by TP's own event-loop
queueing — `prcgTm` spans handler entry to completion, so a backlogged event loop
delays continuation after each `await`. Treat the absolute values as indicative and the
trend as real.

## Result — the breakthrough

| rate | completion | RT p50 | RT p95 | typology p95 |
|---|---|---|---|---|
| 8/s  | 100 % | 57.1 | **79.3** ✓ | 7.4 |
| 24/s | 100 % | 58.1 | **134.2** ✓ | 7.7 |
| 30/s | 100 % | 58.5 | **128.1** ✓ | 7.0 |
| 36/s | 90.8 % | 21 460 | 31 995 ✗ | 4 230 |

**Qualified rate 8 → 30 txn/s.** Typology p95 fell from **2 454.8 ms to 7.0 ms — 350×**.

The important detail is that **round-trip p50 is flat at 57–58 ms from 8 through 30
txn/s**. Flat p50 with rising load is the signature of a pipeline that is not queueing:
per-transaction work is constant and the system is keeping up. Every earlier item showed
p50 climbing with rate.

And this was measured against **~30 000 accumulated transactions**, versus ~3 000 for the
item-00 baseline. Same qualified rate as item-02 but at **10× the data volume**, so the
real improvement is considerably larger than the headline number suggests.

## The new ceiling: 36 txn/s, and it is connections again

At 36 txn/s: 90.8 % completion, **96 leaked Valkey fan-in sets**, **134
`too many clients` errors** — the same signature as before. `max_connections` is 200,
and worker scaling multiplied pooled demand (node-postgres defaults to `max: 10` per
pool, per process, and Tazama sets no pool sizing).

**Next item should be connection capacity** — PgBouncer in transaction mode is the
production-grade answer; raising `max_connections` is the quick test.
