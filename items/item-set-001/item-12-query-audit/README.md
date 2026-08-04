# item-12 — Query audit: index the predicates that can't use an index

**Status: partially analysed, not yet applied.** Findings below are established from source
plus the live schema. The `CREATE INDEX` statements are ready to run; each is additive and
reversible.

**Why this item exists:** the 33 rule containers are now the largest CPU consumer
(~560 % combined at 96 txn/s) and the per-rule times are flat (top rule 6.0 ms, no
outliers), so there is no single rule left to win big on. The remaining cost is spread —
which points at a *pattern* rather than a hotspot. Rules 074/075 proved the pattern exists:
a rule queried a JSONB path while the table already had an **indexed generated column** for
the same value. Fixing that one instance gave 667× on the query.

---

## Finding 1 — `account_holder` is scanned ~26 k times, and the fix looks like one index

`pg_stat_user_tables` on `event_history`:

```
account_holder | seq_scan=26661 | seq_tup_read=1029181 | idx_scan=280017 | n_live_tup=32798
```

**Where it comes from:** `frms-coe-lib/src/builders/eventHistoryBuilder.ts` only ever
**INSERTs** into `account_holder` (`saveAccountHolder`, line 79) — there is no SELECT
anywhere in the shared builder. So the scans originate in a rule's own query.

**Prime suspects:** rules **083** ("Multiple accounts associated with a debtor") and **084**
("Multiple accounts associated with a creditor"). To answer that question you must start
from an *account*, find its holding *entity*, then count that entity's other accounts.

**The likely defect:** the only index on the table comes from the upsert conflict target,
`(source, destination, tenantid)` — i.e. **`source` (entity) leading**. But 083/084 need to
traverse the other direction, from `destination` (account) to `source` (entity).
`destination` is not the leading column, so that lookup **cannot use the index** and
degrades to a sequential scan.

```sql
-- ready to run, no code change:
CREATE INDEX IF NOT EXISTS idx_ah_destination_tenant
  ON account_holder (destination, tenantid) INCLUDE (source);
ANALYZE account_holder;
```

**Must be confirmed before claiming a win** — verify with `EXPLAIN ANALYZE` on the actual
rule-083/084 query, and check `seq_scan` stops rising after the index is added.

---

## Finding 2 — the cast-on-text-column pattern, likely across many rules

`rule-011/src/rule-011.ts:73`:

```sql
AND CreDtTm::timestamptz <= $2::timestamptz
```

`event_history.transaction.credttm` is a **text** generated column, and there are two btree
indexes with it: `idx_tr_cre_dt_tm (credttm, tenantid)` and
`idx_tr_source_txtp_credttm (source, txtp, credttm, tenantid)`. Wrapping the column in
`::timestamptz` makes the predicate non-sargable, so Postgres can use the
`(source, txtp)` prefix but **cannot use `credttm` for the range** — it filters those rows
after reading them.

The values are ISO-8601 ending in `Z`, which sort **lexicographically identically to
chronologically**, so the cast appears unnecessary: `AND CreDtTm <= $2` would be both
correct and index-usable.

**Nearly every rule does a time-window query**, so in aggregate this may cost more than
074/075 did. Confirming it needs the other 31 rule sources.

> **This one cannot be fixed with an index or a generated column.** `text::timestamptz` is
> STABLE, not IMMUTABLE, and Postgres rejects non-immutable expressions in both generated
> columns and index expressions. It requires either the SQL changed to compare as text, or
> a real `timestamptz` column populated by trigger. **Code change, upstream.**

---

## Finding 3 — condition queries have no usable index (dormant here, real in production)

`eventHistoryBuilder.ts` `getConditions` (line 213), `getEntityConditionsByGraph` (388) and
`getAccountConditionsByGraph` (460) filter entirely on JSONB paths with casts:

```sql
WHERE (condition #>> '{xprtnDtTm}')::timestamp > $2
WHERE t.condition->'ntty'->>'id' = $1
  AND t.condition->'ntty'->'schmeNm'->>'prtry' = $2
  AND (t.condition #>> '{incptnDtTm}')::timestamptz < NOW()
  AND t.condition->'acct'->'agt'->'finInstnId'->'clrSysMmbId'->>'mmbId' = $3
```

None of these have indexes. **Currently free** — `event_history.condition` has **0 rows**
in this deployment, so the planner never does real work. **It would be a serious cost in
production**, where conditions exist and event-flow evaluates them per transaction. The
equality predicates are indexable today:

```sql
-- only worth adding once conditions are actually in use:
CREATE INDEX IF NOT EXISTS idx_cond_ntty_id
  ON condition ((condition->'ntty'->>'id'), tenantid);
CREATE INDEX IF NOT EXISTS idx_cond_acct_id
  ON condition ((condition->'acct'->>'id'), tenantid);
```

The `::timestamptz` casts on `incptnDtTm`/`xprtnDtTm` have the same immutability problem as
Finding 2 and cannot be indexed as written.

---

## Finding 4 — one rule is already well optimised, and it's a model for the others

`rule-011` uses a **named prepared statement**:

```ts
const queryResult = await databaseManager._eventHistory.query<QueryResult>({
  name: 'rule-011-creditor-history',
  text: queryString,
  values: [creditorAccount, currentPacs002TimeFrame, tenantId],
});
```

With a name, the pg driver prepares the statement once per pooled connection and skips
re-planning on every subsequent call. Its own comment says so. It also queries the real
`source` column rather than a JSONB path, and does a single-pass parse instead of
validating then re-parsing.

**Worth checking how many of the other 32 rules do this** — unnamed statements re-plan on
every execution, and at 34 rule invocations per transaction that is a lot of repeated
planning. Planning time on the 074 probe was 1.4–2.9 ms, which is comparable to some rules'
entire execution time.

---

## Not yet done

- Fetch and classify the other **31 rule sources** (needs `gh api`; the CLI is v2.4.0 so
  there is no `gh search`).
- `pg_stat_statements` to rank queries by total time instead of inferring from seq-scan
  counters. Needs a Postgres restart to load the library.
- Confirm Finding 1 with `EXPLAIN ANALYZE` before applying.
- Re-measure and record the delta.

## Honest expectation

Finding 1 is a single index and plausibly worth real throughput if 083/084 are indeed
scanning. Findings 2 and 4 are probably larger in aggregate but need code changes upstream.
Finding 3 buys nothing today and matters only once conditions are in use.

**Do not expect another 28× here.** The APM fix removed the last gross inefficiency; the
system is now genuinely CPU-bound with load spread across all 44 containers, so remaining
wins are incremental unless the O(R²) fan-in is addressed.

---

# RESULT

## Finding 1 confirmed and fixed — the diagnosis was exactly right

The only index on `account_holder` was `account_holder_pkey (source, destination, tenantid)`
— **source-leading** — so the destination→source traversal rules 083/084 need could not use
it. `EXPLAIN ANALYZE` on that predicate:

| | plan | buffers | time |
|---|---|---|---|
| before | Parallel Seq Scan, 58 933 rows removed by filter | 3 289 | **31.727 ms** |
| after | **Index Only Scan** (`Heap Fetches: 0`) | — | **0.128 ms** |

**248× faster**, and index-only thanks to `INCLUDE (source)`.

Counter proof across item-12's 7 920 transactions:

| counter | before | after | delta |
|---|---|---|---|
| `seq_scan` | 26 661 | 26 666 | **+5** (effectively stopped) |
| `seq_tup_read` | 1 029 181 | 1 382 781 | +353 k (residual) |
| `idx_scan` | 280 017 | **575 942** | **+295 925** |

Sequential scanning of this table has stopped; the new index absorbed ~296 k lookups.

## Throughput effect: real but not isolable

| rate | completion | RT mean | RT p50 | RT p95 |
|---|---|---|---|---|
| 48/s | 100 % | **61.8** ✓ | 34.0 | 236.2 |
| 60/s | 100 % | **59.1** ✓ | 34.1 | 134.9 |
| 72/s | 100 % | 341.9 ✗ | 179.7 | 1 287 |
| 84/s | 100 % | 15 977 ✗ | 17 101 | 28 497 |

Qualified: **60 txn/s** — lower than item-09's 84, but that cannot be read as a regression:

1. **Data volume grew 60 %** — ~60 k rows at item-09 to **96 657** now. Rule cost is
   history-sensitive, so every later run is measured on a harder system.
2. **Knee variance is 5–50×** (established in item-11). The same 72 txn/s has now measured
   96.5 / 213 / 113 / 341.9 ms across four sweeps.

**Verdict: the index is correct and provably eliminated the scans, but its throughput
contribution is smaller than the measurement noise at this data volume.** Keep it — it costs
nothing, removed ~296 k sequential scans, and its value grows with history. Do not claim a
TPS number for it.

## Still open

- The other **31 rule sources** were never fetched (the tooling outage blocked `gh api`), so
  Findings 2 and 4 remain hypotheses drawn from the two rules available locally.
- `pg_stat_statements` — still the right way to rank queries by total time rather than infer
  from seq-scan counters. Needs a Postgres restart.
- Finding 3 (condition indexes) — deliberately not applied; `condition` has 0 rows here.
