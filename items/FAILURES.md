# What worked, what didn't, and what tripped us up

Companion to `CHANGELOG.md`. This is the negative-results file — the things worth knowing
so nobody spends the time twice.

---

## ✅ What worked (in order of measured value)

| change | gain | why it worked |
|---|---|---|
| **Index the JSONB path rule-007 scans** | up to **1202×** | It full-scanned a 192 k-row table once per historical EndToEndId. Only visible with realistic per-account history |
| **`APM_ACTIVE=false` on the hot path** | **28×** at matched rate | TP creates a span per handler invocation (34/txn) with transaction-ID-interpolated names, 100 % sampling, shipped to a host with 348 MB free |
| **TP `LOCAL_CACHE_ENABLED=true`** | typology **2455 → 7 ms** | Every rule-result message was issuing a live `SELECT` for typology config — 34 per transaction |
| **Expression indexes for rules 074/075** | **667×** on the query | Same defect class as rule-007 |
| **TP `MAX_CPU` 2 → 8** | 3× | TP was genuinely pegged at its 200 % two-worker cap at only 10 txn/s |
| **NATS `-DVV` → `-m 8222`** | ~0.75 core | Debug+trace logging of every message, consumed by nothing. Also made `/varz` readable for the first time |
| **`max_connections` 200 → 600** | correctness | Bought completion (lossless 30 → 108 txn/s), not latency |
| **PG planner constants** | lossless 60 → 84 | Whole DB (1.2 GB) already fits in `shared_buffers`, but `effective_cache_size=4GB` and `random_page_cost=4` told the planner otherwise |

---

## ❌ What did NOT work

### ED/TADP `MAX_CPU` 1 → 4 — tried twice, no effect
Items 03 and 05. Neither service was ever at its cap once measured properly. TP's latency is
34 *sequential* Valkey round trips — I/O wait — and more workers cannot shorten I/O wait.
**Lesson:** check a service is actually at `MAX_CPU × 100 %` before adding workers.

### `LOCAL_CACHE_ENABLED=true` on ED/TADP/EF — regressed, reverted
Item 10. The *identical* change was a 350× win on TP. Here 72 txn/s went 96.5 → 213 ms.
**Lesson:** a fix that works on one service does not generalise across services.

### Second rule shard on `.34` — mechanically correct, still lost
Item 16. Verified it sharded rather than duplicated (71.0 msgs/txn unchanged, ratio 1.00,
400/400 completion) and it genuinely freed `.32` (idle 14 % → 41 %). But 60 txn/s went
82.5 → 247.7 ms.
**Why:** the broker and the fan-in state (Valkey) stay on `.32`, so every rule message costs
two cross-host NATS hops — ~68 extra network legs per transaction. **Traded latency for CPU,
and the SLA measures latency.** A second host only helps if it also carries a NATS cluster node.

### `NODE_ENV=production` — skipped on purpose
Looked like free money (sync `console` → async pino). But env files write `LOG_LEVEL='info'`
**with quotes**, and docker-compose's `env_file` parser leaves a trailing one, so containers
see `LOG_LEVEL=info"`. That matches no case in the logger's `switch` and falls through to
`default: break` — **logging is already a no-op platform-wide.** Production mode would buy
nothing, and "fixing" the quoting would *add* cost.

### Two indexes I added that were never used
- `idx_ah_destination_tenant` (item 12): **1 scan** — my own EXPLAIN probe — vs 575 941 on
  `account_holder_pkey`. Rules 083/084 bind `accounts.source`, the *leading* PK column.
- `idx_pacs008_dc_cdtracctid` (item 04): **0 scans, 11 MB** of pure write amplification. Only
  the debtor-side twin is used.

Both dropped. **Lesson: an `EXPLAIN` on a query you invented proves nothing.** Confirm with
`pg_stat_user_indexes` after the fact.

### The audit's source-side index — measured and rejected
`idx_tr_source_txtp_txsts_credttm` looked compelling on paper (14 rules affected). On a real
109-transaction account the plan was *already* an Index Scan at 118 buffers / 2.2 ms, and the
`txsts` filter **removes zero rows**. The remaining cost is a `Sort` forced by a cast, which
no index can fix. Would have added write cost for nothing.

---

## 🚧 Blocked, and why

### The 28-rule `::timestamptz` cast — a correctness trap, not a perf win
28 of 31 rules write `CreDtTm::timestamptz <= $2::timestamptz`, making the predicate
non-sargable on an indexed text column. Removing the cast looked like the largest aggregate
win available.

**It would have introduced a silent correctness bug.** `credttm` is not uniformly formatted:

| length | rows | example |
|---|---|---|
| 24 | 192 319 | `2026-07-29T12:28:01.413Z` |
| **25** | **1 000** | **`2026-06-06T01:09:57+05:00`** |

Text order ≠ chronological order across those two formats. **Normalize the data first.** And
it cannot be fixed with a generated column or index expression — `text::timestamptz` is
STABLE, not IMMUTABLE, so Postgres rejects it in both.

### TP's O(R²) fan-in — no longer the bottleneck
`MULTI[SADD, SMEMBERS]` plus a protobuf decode of the whole growing set on every rule result:
595 decodes per transaction at 34 rules. Largest *theoretical* win, but TP now measures
3.8 ms, so fixing it would buy little until something else moves.

---

## 🔬 Untested hypothesis worth chasing next

**Query planning time may dominate execution time by 10–16×.**

Observed in the `EXPLAIN ANALYZE` output collected along the way:

```
Planning Time: 1.668 ms   Execution Time: 0.164 ms     (10x)
Planning Time: 2.944 ms   Execution Time: 0.186 ms     (16x)
```

Once the indexes landed, execution collapsed to fractions of a millisecond while planning
stayed put. And **32 of 33 rules use unnamed statements**, so they re-plan on *every*
execution. At 60 txn/s × 34 rules = 2 040 queries/sec, ~1.5 ms of planning each would be
roughly **300 % of a CPU spent purely on planning** — which is suspiciously close to the
243–289 % Postgres was measured at.

Two ways to test, one cheap:

1. **Cheap, no code change:** planning cost scales with the number of indexes the planner must
   consider. `event_history.transaction` carries 6 indexes, one of which (`idx_tr_cre_dt_tm`)
   has **33 scans** against millions. Dropping near-dead indexes should measurably cut planning
   time for all 34 rules at once.
2. **Real fix, needs code:** give every rule a `name:` on its query object, as rule-011's fork
   already does. The pg driver then prepares once per pooled connection and skips re-planning.
   The SQL is a module-level constant in nearly every rule, so this is mechanical. Two
   exceptions need care: **rule-008** mutates `query.text` with a conditional `LIMIT`, and
   **rule-078** switches text on `process.env.QUOTING`.

This is the most promising untested lever and it was not reached before connectivity dropped.

---

## ⚠️ Measurement traps that cost real time

1. **Synthetic data hid the real bottleneck for 12 items.** Fresh random accounts meant
   192 365 accounts had exactly ONE transaction, so history-scanning rules — the platform's
   dominant cost — had nothing to scan. Every number from items 00–12 was ~30× optimistic.
   **Always use `HOT_ACCOUNTS=50`.**
2. **Near the knee the system is bimodal**, swinging 5–50×. The same 72 txn/s measured
   96.5 / 213 / 113 / 341.9 ms across four sweeps. A 30-second sample locates a knee; it
   cannot certify a rate. Use 3 × 5 min at fixed data volume, worst case.
3. **Data volume grows during testing** (3 k → 96 k rows here) and rule cost is
   history-sensitive, so later items are measured on a harder system.
4. **Never start a sweep within ~2 min of an overload probe.** Doing so once produced a
   completely bogus item-10 result (kept as `evidence-CONTAMINATED/`).
5. **The gate definition must be fixed before quoting a progression.** Items 00–07 were scored
   on p95 and 08+ on mean; mixing them produced a bogus "+950 %" headline. Restated: +500 %.
6. **Changes landing from outside the exercise silently corrupt attribution.** A TMS image
   swap landed mid-item-02 sweep.
7. **`docker stats` memory limits are wrong on these hosts** (shows 7.485 GiB against 31 GiB
   real) — a stale value from before the vCPU/RAM hot-add. Use host-level metrics.
8. **Opening an SSH session per metric sample tripped port-22 rate limiting**, locking us out
   for ~15 min. Fixed with `ControlMaster` multiplexing in `~/.ssh/config.tazama`.
