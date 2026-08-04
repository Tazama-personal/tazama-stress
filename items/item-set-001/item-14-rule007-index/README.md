# item-14 — Index the JSONB path rule-007 scans (the real bottleneck)

**Change applied:**

```sql
CREATE INDEX idx_pacs008_jsonb_e2eid ON pacs008
  (((document -> 'FIToFICstmrCdtTrf' -> 'CdtTrfTxInf' -> 'PmtId' ->> 'EndToEndId')), tenantid);
ANALYZE pacs008;
```

**Why:** item-13 showed that with realistic per-account history rule-007 costs **1 942 ms
average** — 160× the next rule and ~94 % of all rule CPU. Its query
(`frmscoe/rule-007/src/rule-007.ts`, second query) filters on a raw JSONB path:

```sql
WHERE (document -> 'FIToFICstmrCdtTrf' -> 'CdtTrfTxInf' -> 'PmtId' ->> 'EndToEndId')
        = ANY($1::text[])
  AND tenantId = $2;
```

This is the **third confirmed instance of the same defect class** as rules 074/075: a JSONB
path predicate with no index, full-scanning `pacs008`. It explodes with hot accounts because
the driving CTE returns one EndToEndId per historical transaction — up to 109 per account —
and each one triggers a full scan of a 192 k-row table.

`EXPLAIN ANALYZE` on the predicate:

| | plan | buffers | time |
|---|---|---|---|
| before | Parallel Seq Scan, 34 141 rows filtered *per worker* | **25 615** | 273 ms/worker |
| after | **Index Scan** | **3** | **0.121 ms** |

## Result — measured on the realistic workload

| rate | completion | RT mean | item-13 (same workload) | gain |
|---|---|---|---|---|
| 12/s | 100 % | **33.4** ✓ | 1 147.0 | **34×** |
| 24/s | 100 % | **36.9** ✓ | 18 194.4 | **493×** |
| 36/s | 100 % | **44.2** ✓ | 35 798.3 | **810×** |
| 48/s | 100 % | **52.4** ✓ | 62 982.9 | **1 202×** |
| 60/s | 100 % | **190.3** ✓ | 77 696.2 (32.8 % completion) | — |

**Max TPS at the SLA on realistic data: 0 → 60 txn/s.** Completion 77.6 % → **100 %**.
Leaked fan-in sets **1 178 → 0**. Every rate tested passed, so **60 is the highest rate
tried, not a proven ceiling.**

## Preferred long-term fix

The table already has a generated stored column `endtoendid` indexed by
`pacs008_pkey (endtoendid, tenantid)`. Changing the rule to `WHERE EndToEndId = ANY($1)`
would use it with no extra index — and rules **028** and **078** already write it that way
on this very table, so the correct idiom exists in the codebase. Worth filing upstream; the
expression index here achieves the same plan with no code change.

## Housekeeping done in this item

- **Dropped `idx_ah_destination_tenant`** (added in item-12). `pg_stat_user_indexes` showed
  **1 scan** — my own EXPLAIN probe — against 575 941 on `account_holder_pkey`. Rules 083/084
  bind to `accounts.source`, the *leading* PK column, so my index was never used. item-12's
  claimed win was a mis-attribution; corrected there.
- **Dropped `idx_pacs008_dc_cdtracctid`** (added in item-04). **0 scans, 11 MB** of pure
  write amplification — only the debtor-side index (`idx_pacs008_dc_dbtracctid`, 172 899
  scans) is actually used.
- **Did NOT drop `idx_tr_pacs002_accc`** despite an audit recommendation to: it has
  **40 260 scans**. Verified before acting.
