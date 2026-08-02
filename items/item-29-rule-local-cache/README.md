# item-29 — `LOCAL_CACHE_ENABLED` on the rule tier (PREMISE REFUTED, no sweep run)

**Verdict: not a change. The flag was already set on all 33 rule containers.**
Cost to establish: one `docker inspect` loop. No load run was spent.

## The hypothesis

`rule-executer` calls `databaseManager.getRuleConfig()` on every invocation
(`src/controllers/execute.ts:77`), and `frms-coe-lib` caches that result only when
`manager.nodeCache` exists, which requires `LOCAL_CACHE_ENABLED`
(`src/builders/configurationBuilder.ts:38`, `src/config/localcache.config.ts:17` —
`Boolean(undefined)` is `false`). If unset, each transaction would issue 33 unnamed,
re-planned `SELECT`s against the configuration DB for static rows.

The precedent was exact: item 06 set the same flag on the typology processor, which was
doing the same thing through `getTypologyConfig()`, and the typology stage went
**2 455 ms → 7.0 ms**. Items 06 and 10 covered TP, ED, TADP and EF only. Nothing in 28
items had checked the rule tier, which is now the largest CPU consumer on `core`.

## The measurement

```
rule containers=33  not-true=0
```

Every rule container already carries:

```
LOCAL_CACHE_ENABLED=true
LOCAL_CACHETTL=300
NODE_ENV=production
LOG_LEVEL=error
APM_ACTIVE=false
MAX_CPU=1
```

So configuration lookups in the rule tier are served from an in-process `NodeCache` with a
300-second TTL, and the 33 config queries per transaction do not exist. The
`configuration.rule` table holds 33 rows and is not being hit at rate.

## What this rules out

- The rule tier's Postgres load is **entirely** its own history queries. None of it is
  configuration lookup. Any future claim that config queries are a cost in the rule tier
  is now closed.
- It also means the 243–289 % Postgres CPU measured in session 2 was all history scanning
  and planning, which *raises* the expected value of named prepared statements
  (iteration 2) rather than lowering it.

## Note for the next person

This is why the roadmap put a two-minute premise check ahead of a 45-minute sweep. The
reasoning behind the hypothesis was sound and the precedent was real; the fact was simply
already true. Check the fact first.
