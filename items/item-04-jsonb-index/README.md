# item-04 — Index the JSONB path that rules 074/075 actually query

**Change applied:** two expression indexes on `raw_history.pacs008`:

```sql
CREATE INDEX idx_pacs008_dc_dbtracctid ON pacs008 ((document->'DataCache'->>'dbtrAcctId'), tenantid);
CREATE INDEX idx_pacs008_dc_cdtracctid ON pacs008 ((document->'DataCache'->>'cdtrAcctId'), tenantid);
ANALYZE pacs008;
```

**Why:** the per-rule timings stored in every evaluation document showed rule cost
*tripling* as the test data accumulated, while data prep stayed flat:

| hour (UTC) | evaluations | Σ 34 rules | typology | data prep |
|---|---|---|---|---|
| 12:00 | 6 609 | 205.9 ms | 480 ms | 6.1 ms |
| 13:00 | 9 915 | **637.5 ms** | 1 777 ms | 6.0 ms |

Two rules caused all of it:

| rule | early | late | growth |
|---|---|---|---|
| **075** — distance from habitual locations (debtor) | 39.7 ms | **357.0 ms** | **+799 %** |
| **074** — distance over time from last txn location | 33.8 ms | **140.5 ms** | **+316 %** |
| the other 32 rules | — | — | +6…16 % |

Together 074 and 075 accounted for **78 % of all rule CPU**.

`rule-074/src/rule-074.ts:88` filters on the raw JSONB path:

```sql
WHERE document -> 'DataCache' ->> 'dbtrAcctId' = $2
```

`EXPLAIN ANALYZE` on exactly that predicate, before the fix:

```
Seq Scan on pacs008   Rows Removed by Filter: 16704   Buffers: shared hit=4153
Execution Time: 124.137 ms
```

A **full table scan, once per transaction**, whose cost grows linearly with history
forever. The irony: `pacs008` already carries a generated column
`debtoraccountid` **with an index on it** (`idx_pacs008_dbtr_acct_id`) — the rule
simply queries the JSONB path instead of the indexed column.

After the fix, same predicate:

```
Index Scan using idx_pacs008_dc_dbtracctid   Buffers: shared read=3
Execution Time: 0.186 ms
```

**667× faster; 4 153 buffer pages → 3.**

**Preferred long-term fix:** change rules 074/075 to filter on the existing
`debtoraccountid` / `creditoraccountid` generated columns, which are already indexed.
That needs a code change and image rebuild. The expression indexes here achieve the
same plan with no code change, and are worth keeping either way since they match the
queries as written.

**Expected effect:** total rule CPU should fall from ~637 ms back toward ~140 ms per
transaction, which should be the largest throughput gain of any item so far.
