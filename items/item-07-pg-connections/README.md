# item-07 — Raise the PostgreSQL connection ceiling

**Change applied:** `ALTER SYSTEM SET max_connections = 600` (from 200) on
`10.10.80.34`, then restart the postgres container.

**Why:** connection exhaustion has been the hard wall at every stage of this exercise,
and it reappeared at 36 txn/s in item-06 with the same three-way signature it always
produces:

```
completion            : 90.8 %  (981 of 1080)
leaked Valkey fan-in sets : 96      (type=set, ttl=-1)
"too many clients" errors : 134
```

The mechanism, established earlier and unchanged: all 34 rules complete and land in
Valkey, TP passes its fan-in gate, then a Postgres call fails for want of a connection,
so TP throws before publishing and before `deleteKey` — leaving a complete-but-orphaned
fan-in set and no verdict. Every lost transaction has already burned its full rule CPU.

Demand is structural. Tazama sets **no pool sizing anywhere** — every builder passes
only host/port/database/user/password to `new Pool()` — so node-postgres defaults apply:
`max: 10` per pool, **per process**, with `connectionTimeoutMillis: 0` (an unbounded
acquire queue, which is why starvation shows up as latency rather than errors). Worker
scaling therefore multiplies connection demand:

| service | pools | workers | connections at max |
|---|---|---|---|
| 33 × rule processor | 3 each | 1 | 990 |
| typology-processor | 1 | 8 | 80 |
| event-adjudicator (TADP) | 2 | 4 | 80 |
| event-director | 1 | 4 | 40 |
| tms-service | 2 | 2 | 40 |
| event-flow | 1 | 1 | 10 |
| **potential total** | | | **≈ 1 240** |

Observed usage was 83–90 connections at 30 txn/s, so 600 gives real headroom without
pretending to cover the theoretical peak.

**Memory check:** 600 × ~8 MB worst case ≈ 4.8 GB, plus 4 GB `shared_buffers`, against
31 GiB with 28 GiB available. Comfortable.

**This is the quick test, not the production answer.** 600 Postgres backends on 16 cores
carries real snapshot/context-switch overhead. **PgBouncer in transaction mode** is the
correct fix — it multiplexes many client connections onto a small server pool and would
let `max_connections` come back down. Recommended as a follow-up item.

**Expected effect:** the 36 txn/s cliff should move right; completion should return to
100 % at 36 and above.
