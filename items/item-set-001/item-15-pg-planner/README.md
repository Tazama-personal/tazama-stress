# item-15 — PostgreSQL planner constants

**Change applied** (all reloadable — no restart):

```sql
ALTER SYSTEM SET effective_cache_size = '24GB';   -- was 4 GB
ALTER SYSTEM SET random_page_cost = 1.1;          -- was 4
ALTER SYSTEM SET effective_io_concurrency = 200;  -- was 16
SELECT pg_reload_conf();
```

**Why:** the whole database is only **1.2 GB** (`event_history` 425 MB, `raw_history` 462 MB,
`evaluation` 315 MB) against `shared_buffers` of 4 GB — so **everything already lives in
RAM**. Yet the planner was told otherwise:

- `effective_cache_size = 4 GB` on a 31 GiB host with 27 GiB free — it assumed almost no
  OS cache.
- `random_page_cost = 4` — the spinning-disk default, i.e. a random read costs 4× a
  sequential one.

Together those bias the planner **toward sequential scans and away from index scans** — the
exact pathology fixed rule-by-rule in items 04, 12 and 14. This is the structural version of
those fixes: it changes plan *choices* across all 34 rules at once rather than one query.

## Result

| rate | completion | RT mean | item-14 (same workload) |
|---|---|---|---|
| 48/s | 100 % | 104.2 ✓ | 52.4 |
| 60/s | 100 % | **82.5** ✓ | 190.3 |
| 72/s | 100 % | 577.5 ✗ | — |
| 84/s | 99.9 % | 14 348.9 ✗ | — |

**Qualified stays 60 txn/s. Lossless extended 60 → 84 txn/s** (100 % completion at 84,
2 of 2520 short). At the 60 txn/s boundary the mean more than halved, 190.3 → **82.5 ms**.

**Verdict: a modest, real improvement in headroom rather than a higher qualified rate.** The
48 txn/s point went the other way (52 → 104 ms), which is knee variance, not a regression —
the same 5–50× spread documented in item-11.

## Also checked, and not worth changing

- **`.32` memory is not a constraint**: 31 GiB with 23 GiB available; largest container is TP
  at 850 MiB. (`docker stats` still shows a stale 7.485 GiB limit — a hot-add artifact, see the
  audit report.)
- **The audit's source-side index** (`idx_tr_source_txtp_txsts_credttm`) was measured and
  **rejected**. On a real 109-transaction account the existing plan is already
  `Index Scan using idx_tr_source_txtp_credttm`, 118 buffers, 2.2 ms, and the `txsts` filter
  **removes zero rows**. The remaining cost is a `Sort` forced by the cast in `ORDER BY`, which
  an index cannot fix. Adding it would buy nothing and cost write amplification on a table
  taking an insert per transaction.
