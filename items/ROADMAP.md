# Iteration roadmap — session 3

Method for this session, agreed with the user:

1. **One bottleneck per iteration.** Find → fix → measure → keep or revert. No bundling;
   bundled changes cannot be attributed, and item-10 already proved that a change which
   wins 350× on one service regresses on another.
2. **Every iteration leaves a `REPORT.md`** with a per-service breakdown and charts, not
   just a `metrics.json`. Generated automatically by `_lib/report-md.js` at the end of
   `_lib/sweep.sh`.
3. **Per-service evidence decides what iteration N+1 is.** Raw observability is not the
   product; the ranked per-service cost table is.

Starting point: **84 txn/s certified** at worst-case mean 104.6 ms
(`item-27-final-certify`, 261–277 k pacs002 rows). 90 is bimodal, 96 fails.

---

## New instrumentation backing this session

Added before iteration 1, because the previous sessions could rank *stages* but not
*services*, and the ceiling is a CPU wall spread across 44 containers with no single
service at its cap. You cannot attribute a CPU wall from stage timers.

| addition | what it answers |
|---|---|
| `_lib/cpu-snapshot.sh` | CPU-seconds consumed **per container** across a rate stage, from cgroup counters differenced before/after. Not `docker stats` — that costs 1–2 s of the SUT's own CPU per sample and returns an instantaneous rate. |
| `rules_R<rate>.csv` in evidence | per-rule `prcgTm` (n, mean, p95, max) over exactly the transactions in that stage, unnesting **every** typology (not `typologyResult[0]`) and de-duplicating |
| `services` block in `metrics.json` | the above, plus host busy/idle and run queue, normalised to **CPU-ms per transaction** |
| `_lib/report-md.js` | `REPORT.md` per item: mermaid latency-vs-rate chart, per-service CPU bars, per-rule bars, stage bars, unattributed-time check, diff against a baseline item |

`cpu_ms_per_txn` is the number that matters: it is the cost you can *remove*, denominated
per transaction, so it is directly comparable across services and across rates.

---

## Iteration 1 — `LOCAL_CACHE_ENABLED` on the 33 rule containers

**Status: REFUTED on 2026-08-03, no sweep spent. See `item-29-rule-local-cache/`.**
All 33 rule containers already carry `LOCAL_CACHE_ENABLED=true` and `LOCAL_CACHETTL=300`.
The 33 configuration queries per transaction do not exist. Useful consequence: the
243–289 % Postgres CPU measured in session 2 is *entirely* history queries and their
planning, which raises the value of iteration 2 rather than lowering it.

The reasoning below is kept because the hypothesis was sound and only the fact was wrong.

<details><summary>Original hypothesis</summary>

Config-only, no build, no deploy.

**Why this is first.** `rule-executer` calls `databaseManager.getRuleConfig()` on **every
single invocation** (`src/controllers/execute.ts:77`). In `frms-coe-lib`
(`src/builders/configurationBuilder.ts:40-70`) that method is a plain
`SELECT configuration FROM rule WHERE ruleId=$1 AND ruleCfg=$2 AND tenantId=$3` and is
cached **only** when `manager.nodeCache` exists — which is only when
`LOCAL_CACHE_ENABLED` is set (`src/config/localcache.config.ts:17`, `Boolean(undefined)`
is `false`).

So with the flag unset, one transaction costs **33 extra configuration-DB queries** that
return byte-identical static rows every time. They are unnamed statements, so Postgres
re-plans all 33.

The precedent is exact and already measured in this repo. Item 06 set the same flag on
the typology processor, which was doing the same thing via `getTypologyConfig()`:

> typology stage p95 **2 455 ms → 7.0 ms (350×)** — items/CHANGELOG.md:28

**The rule tier has never been checked for it.** Items 06 and 10 covered TP, ED, TADP and
EF only. The rule tier is now the largest CPU consumer on `core` (~560 % combined) and the
configuration DB sits on the Postgres host that measured 243–289 % CPU on planning.

**Counter-evidence that keeps this honest:** item 10 applied the identical flag to
ED/TADP/EF and it *regressed* — 72 txn/s went 96.5 → 213 ms, and it was reverted
(items/CHANGELOG.md:32). The change does not generalise. That is the reason it gets its
own measured iteration rather than being assumed.

**Procedure**

```bash
# 0. verify the premise before spending a sweep on it
ssh -F ~/.ssh/config.tazama core \
  'docker inspect tazama-rule-074-1 --format "{{json .Config.Env}}" | tr "," "\n" \
   | grep -E "LOCAL_CACHE|NODE_ENV|LOG_LEVEL"'
# also: is the configuration DB actually being hit 33x/txn?
ssh -F ~/.ssh/config.tazama pg 'docker exec tazama-stack-postgres-1 \
  psql -U postgres -d configuration -c "select relname, seq_scan, idx_scan from pg_stat_user_tables;"'

# 1. anchor run at the known-good rate, current data volume, BEFORE the change
cd items
HOT_ACCOUNTS=50 RATES="84" DUR=45 DRAIN=60 \
  bash _lib/sweep.sh item-29-rule-local-cache/before "anchor before rule local cache"

# 2. apply to the shared rule env file and recreate the rule services
#    (recreate, NOT restart -- trap 6). Note the env var name is LOCAL_CACHETTL,
#    with no underscore before TTL, and NodeCache TTL is in SECONDS.
RULESVCS=$(ssh -F ~/.ssh/config.tazama core \
  "docker ps --format '{{.Names}}' | grep -oP '^tazama-\Krule-[0-9]+(?=-1$)'" | tr '\n' ' ')
bash _lib/apply-env.sh rule-executer.env \
  "LOCAL_CACHE_ENABLED=true;LOCAL_CACHETTL=300" "$RULESVCS"

# 3. after run, same rate first so the anchor is comparable, then push
HOT_ACCOUNTS=50 RATES="84 90 96" DUR=45 DRAIN=60 \
  bash _lib/sweep.sh item-29-rule-local-cache/after "rule tier local cache on"
```

**Expected signature if the hypothesis is right:** Postgres CPU falls sharply, per-rule
`prcgTm` falls by roughly one config round trip each (~2–3 ms), and the rule containers'
`cpu_ms_per_txn` drops. **If Postgres CPU does not move, the premise was wrong** — the
flag was already set — and this iteration ends as a recorded negative result.

**Risk:** rule configuration changes stop taking effect for up to `LOCAL_CACHETTL`
seconds. Irrelevant for a perf rig; must be stated if it goes to production.

</details>

---

## Iteration 1a — restore data volume (prerequisite, not an optimisation)

**Status: running 2026-08-03.**

The rig was found with **3 000 pacs002 rows**. The certified 84 txn/s was measured on
**261–277 k**. Schema, indexes and the `ingest_at`/`written_at` instrumentation all
survived, so the database was truncated rather than rebuilt — but every number measured
at 3 k rows would be the documented ~30× optimistic trap (CONTINUE.md trap 1), because
history-scanning rules would have nothing to scan.

Restoring by driving real load (`_lib/fill-history.sh`, 257 k transactions at 100 txn/s,
~55 min) rather than bulk SQL: six tables across two databases have to stay mutually
consistent, with generated columns, foreign keys and the exact document shape the
services write. The real ingestion path guarantees that; a hand-written `INSERT..SELECT`
reproducing eight jsonb identifier substitutions per row would fail silently.

Accounts are random during the fill, not hot. `generate-payloads.js` mints its hot pool
fresh on every invocation, so hot accounts never carry cross-run history — what the volume
actually buys is table size, index depth and planner statistics. `HOT_ACCOUNTS=50` belongs
on the measurement run.

---

## Iteration 2 — named prepared statements in the rule tier

Code change. Now unblocked: the user has write access to the whole platform under
`Tazama-personal` and can build and deploy a `feat/performance` branch.

The measurement is already in hand (CONTINUE.md §6):

| | planning | execution |
|---|---|---|
| unnamed, re-planned every call | **1.63–1.84 ms** | ~1.3 ms |
| named, plan cached | **0.15–0.20 ms** | ~1.3 ms |

Planning costs more than the query. 32 of 33 rules use unnamed statements. The fix is a
`name:` on each query object, exactly as the deployed `rule-011` fork already does.

**Sequencing note:** run this *after* iteration 1, not before. Iteration 1 removes 33
queries per transaction outright; there is no point optimising the planning cost of
queries that are about to stop being issued. If iteration 1 lands, re-measure the planning
share before committing to 32 rule rebuilds.

**Two rules need care:** `rule-008` mutates `query.text` with a conditional `LIMIT`, and
`rule-078` switches text on `process.env.QUOTING`. Each needs two names, or a fixed choice
at startup.

**The rig was found still carrying item-28's shim (2026-08-03).** All 33 rule containers
had `__pgAutoNamePatch` present in `/home/app/node_modules/pg/lib/index.js`, with no
`.orig` backups. It lives in each container's writable layer, so it survives
`docker restart`, is reverted by `docker compose up -d`, and — critically — **does not
appear in `docker inspect`**, so no config snapshot would have shown it. A "baseline"
measured in that state would silently have included the change being tested.

`_lib/rule-pg-autoname.sh status|on|off` now makes the state visible and switchable, and
`status` should be run before every sweep until this is either adopted or removed. `off`
strips from the marker line rather than restoring a backup (there was none) and verifies
the result with `node --check` before restarting.

This turns iteration 2 into a clean A/B on one rig: strip → measure → apply → measure.

**Prior attempt, item-28, is inconclusive — not a negative result.** That run reported
28.7 % completion, but its evidence shows `too_many_clients` (201 on TP alone) and
`pacs002_rows_before=3000`, i.e. the database had been reset and `max_connections` was no
longer at 600. The environment, not the change, produced that number. It must be re-run.

**Do not sequence PgBouncer before this** — transaction-mode pooling breaks named prepared
statements.

---

## Iteration 3 — candidate set, chosen from iteration 1–2 evidence

Deliberately not fixed in advance. The per-service table decides. Current candidates,
each with the source already read:

**(a) TMS write batching** — the user's suggestion, and it holds up on the pacs002 path.
`tms-service/src/logic.service.ts:429-438` awaits `saveTransactionHistory()` and then
`saveTransactionDetails()` **sequentially**, two separate Postgres round trips on the
critical path before event-director is notified. They are independent inserts. The pacs008
path (`:355-370`) has three sequential barriers over ~7 statements. Bounded upside:
~1 round trip, call it 3–4 ms of a ~100 ms mean, so ~3 %. Cheap and safe, but it is not
where the wall is — quote it as such.

**(b) The networkMap payload tax.** Every message on the hot path carries the full network
map: event-director → 33 rules, then 33 rules → typology-processor, then TP → TADProc.
That is ~68 protobuf encode/decode cycles of the same static document per transaction, on
`core`, which is the CPU-bound host. TP already holds the network map it needs for
`ruleResultAggregation`. This has never been measured and could be larger than everything
in this list. **Measure the payload size first** before designing anything.

**(c) TP's O(R²) fan-in** — `addOneGetAll` (`frms-coe-lib/src/services/redis.ts:199-219`)
decodes the entire growing member set on every rule result: Σ(1..34) = 595 decodes per
transaction. Largest *theoretical* win, but session 2 measured the patched version at
~0.5 ms/txn against the 297 % CPU that service actually uses, so the model is wrong
somewhere. Do not re-attempt without first explaining that gap.

**(d) Fewer rules per typology** — largest effect available, quadratic in rule count, and
a business decision rather than an engineering one.

---

## Not to be re-attempted

Recorded in `items/FAILURES.md`; repeated here so this document is self-contained.

- Dropping near-dead indexes to cut planner work — 1.75 → 1.70 ms, noise.
- `structuredClone` memoisation of protobuf decode — costs more than the decode.
- `NODE_ENV=production` on the core five — requires `REDIS_AUTH`, Valkey has no password,
  breaks the stack. (Now *fixable* — the user can set `requirepass` — but `LOG_LEVEL=error`
  already captured the win, so the value is near zero.)
- Fire-and-forget ingestion — moves the metric's own start stamp and flatters the number
  without improving true end-to-end latency.
