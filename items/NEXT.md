# Queued work, in expected-value order

Ready to execute. Each becomes an item folder with `README.md` + `evidence/` +
`metrics.json` + `report.html`, same as items 00–11, and a row in `CHANGELOG.md`.

---

## 0. Restate items 00–07 on the mean gate (no re-measurement)

The gate changed at item 08 (p95 → mean), so the scoreboard has a discontinuity. All raw
evidence is retained, so this is pure re-analysis:

```bash
cd items
for d in item-0[0-7]*/; do
  [ -f "$d/metrics.json" ] && python3 _lib/analyze-sweep.py "$d" "$(basename $d)"
done
node _lib/progress.js .
```

Do this first — it costs nothing and makes every later comparison honest.

---

## 1. Rule SQL audit — the biggest remaining seam

**Why:** the 33 rule containers are now the largest CPU consumer (~560 % combined), and
rules 074/075 proved the pattern: a rule queried a **JSONB path** when the table already
had an **indexed generated column** for the same value. Fixing that one instance gave
667× on the query. **The other 32 rules were never audited for the same mistake.**

Two confirmed defect patterns to hunt:

**A — JSONB path instead of the indexed column.**
```sql
-- rule-074/src/rule-074.ts, what it does:
WHERE document -> 'DataCache' ->> 'dbtrAcctId' = $2
-- what it should do (column exists, and is indexed):
WHERE debtoraccountid = $2      -- idx_pacs008_dbtr_acct_id (debtoraccountid, tenantid)
```

**B — cast on an indexed column, which defeats the index.**
```sql
-- rule-011/src/rule-011.ts:
AND CreDtTm::timestamptz <= $2::timestamptz
```
`credttm` is **text** with a btree index. The cast prevents an index range scan. The values
are ISO-8601 ending in `Z`, which sort lexicographically identically to chronologically, so
the cast is probably unnecessary — comparing as text would use the index.

> Note: this one cannot be fixed with a generated `timestamptz` column, because
> `text::timestamptz` is STABLE, not IMMUTABLE, and Postgres rejects non-immutable
> expressions in generated columns and index expressions. It needs either the SQL changed
> to compare as text, or a real `timestamptz` column populated by trigger/default.

Nearly every rule does a time-window query, so pattern B likely costs across the whole
rule tier — potentially bigger in aggregate than 074/075 were.

**How:** fetch all 33 rule sources via `gh api` (the CLI is v2.4.0, so **no `gh search`** —
use `gh api "repos/tazama-lf/rule-XXX/contents/src/rule-XXX.ts" --jq '.content' | base64 -d`),
classify every `WHERE` predicate against the live schema, then apply the fixable ones as
expression indexes (no code change) and file the rest upstream.

---

## 2. Index `event_history.account_holder`

`pg_stat_user_tables` shows **26 661 sequential scans / 1 029 181 tuples read** on a
32 798-row table. Something queries it with no usable index. The rule audit will identify
the caller; the fix is likely a one-line `CREATE INDEX`.

---

## 3. `pg_stat_statements` — replace inference with a ranked list

Currently the only per-query evidence is `EXPLAIN` on queries I guessed at, plus
`pg_stat_user_tables` seq-scan counters. `pg_stat_statements` gives total time per
normalised query, which ranks the real offenders directly.

```sql
ALTER SYSTEM SET shared_preload_libraries = 'pg_stat_statements';
-- restart postgres, then:
CREATE EXTENSION pg_stat_statements;
SELECT pg_stat_statements_reset();
-- run one 60s probe at 72 txn/s, then:
SELECT calls, round(total_exec_time) ms, round(mean_exec_time,2) mean_ms,
       rows, left(query,110) q
FROM pg_stat_statements ORDER BY total_exec_time DESC LIMIT 25;
```

**Requires a Postgres restart** to load the library — that is the only reason this isn't
step 1.

---

## 4. Valkey auto-pipelining (code change, upstream)

`REDIS_IS_CLUSTER=false` means `frms-coe-lib` builds a plain `Redis` client. Only the
**cluster** branch sets `enableAutoPipelining: true` (`services/redis.ts:21-47`).
Meanwhile TP performs **34 sequential Valkey round trips per transaction**. Enabling
auto-pipelining on the non-cluster client would batch those — ioredis supports it for
standalone connections; Tazama simply doesn't set it.

---

## 5. TP's O(R²) fan-in (code change, upstream — largest theoretical win)

TP does `MULTI[SADD, SMEMBERS]` and protobuf-decodes the **entire growing member set on
every rule result**. For 34 rules that is Σ(1..34) = **595 decodes per transaction**.
Quadratic in rule count and unfixable by configuration. Remedies: decode only the new
member, or keep a running count (`SCARD`) instead of re-reading the set. This is why
upstream benchmarks needed 400–500 TP pods against only ~16 rule pods.

---

## 6. Lower-value / housekeeping

- **PgBouncer** in transaction mode, so `max_connections` can come back down from 600.
  600 backends on 16 cores carries real snapshot/context-switch overhead.
- **Resize `.41`** (6 vCPU / 7 GiB, 348 MB free) before ever running APM at rate.
- **`--hot-accounts 50` run** — all measurements used fresh random debtors, so
  history-scanning rules took their cheapest path. This is the production analogue.
- **Certify the number properly**: 3 × 5-minute sweeps at 60/72/84 txn/s at a fixed data
  volume, take the worst case. Current numbers are single 30-second samples, which is why
  84 was not reproducible.
- **Reclaim ~4.5 GB** on `.32` (`docker system prune --volumes` — 3.12 GB unused volumes,
  769 MB dangling images, 669 MB build cache). Check the two active volumes first.

---

## Ceiling, and what would actually move it

Host `.32` is at **14 % idle with a run queue of 75** at 96 txn/s, with no single service
at its worker cap. This is a genuine CPU wall, not a misconfiguration. Items 1, 2, 4 and 5
reduce CPU per transaction and are therefore the only paths to a higher rate on this
hardware. Beyond those: fewer rules per typology (business decision — rule count drives
both the 34-way fan-out and the quadratic fan-in term), a second core host with the rule
tier sharded via NATS queue groups (replicas must **share** `FUNCTION_NAME`), or more vCPU.
