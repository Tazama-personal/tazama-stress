# item-37 — bound the Postgres connection pool (KEPT, largest win of session 3)

**Verdict: kept. Qualified ceiling 60 → 72 txn/s in this item, and 96 after the
follow-on probe and certification (`item-38`, `item-39`).**

## The finding

The ceiling was never CPU. At the rate that failed, nothing was saturated:

| @ 72 txn/s, before | % of a core | its cap |
|---|---|---|
| tp | 264 % | 800 % |
| tms | 71 % | 200 % |
| ed | 63 % | 400 % |
| nats | 51 % | 100 % |
| host | **69.8 % busy**, run queue 1 | |

That is the signature already written down in `CONTINUE.md` §9 — high latency, every
stage small, nothing saturated — so the cost was somewhere the CPU instrument does not
look. Sampling `pg_stat_activity` every 5 s through a 72 txn/s ramp found it:

```
00:43:16 |  10 conns |  1 active |   1 idle | max 600
00:43:28 | 602 conns |  3 active | 581 idle | max 600   <-- at the cap
00:43:34 | 148 conns |  2 active | 138 idle | max 600
```

**581 of 602 connections idle while three did work.**

## Why

`frms-coe-lib` constructs every pool as `new Pool(conf)` with no `max`
(`src/builders/{configuration,rawHistory,eventHistory,evaluation}Builder.ts`), so
node-postgres applies its default of **10 per pool**. A rule opens three pools —
configuration, event_history, raw_history — so 30 per rule and ~990 across the 33-rule
tier, before the core services and their worker clusters, each of which builds its own
pools. Idle connections time out after 10 s, so every rate stage that follows a drain
re-opens them all at once, exhausts `max_connections`, and services take
`too many clients` — which costs transactions their verdicts.

## What was tried first, and why it was wrong

**`max_connections` 600 → 1000 (item-36): reverted.** It is the wrong end to adjust,
because the demand is unbounded — TP alone then logged **635** exhaustion errors. And the
extra backends cost real latency on a 16-core host:

| | max_conn 600 | 1000 (cold) | 1000 (warm) |
|---|---|---|---|
| 48 txn/s | **45.0 ms** | 70.2 | 67.8 |
| 60 txn/s | **98.7 ms** | 146.6 | 140.0 |

It did buy robustness at 72 (completion 99.0 → 100 %, leaks 31 → 0), but paid for it on
the metric that defines the SLA. Reverted to 600 before this item was measured.

## The change

Bound each pool to 4 — still ~15× the 3–9 concurrent connections ever measured in use.
Applied with `_lib/pg-poolmax.sh on 4`, which wraps the Pool constructor in each
container's writable layer, so the hypothesis cost minutes instead of 33 image rebuilds.
The permanent fix is committed upstream in `frms-coe-lib` `feat/performance` (`64c048f`),
adding a shared `getPoolMax()` to all four builders with a `PG_POOL_MAX` override.

## Result

`max_connections` unchanged at 600, TP on the `3.0.0-perf` build in both arms, same
286 k-row dataset. Control is `item-34`.

| rate | before | after | |
|---|---|---|---|
| 48 txn/s | 45.0 ms | **37.0 ms** | −18 % |
| 60 txn/s | 98.7 ms | **44.7 ms** | −55 % |
| 72 txn/s | **3132 ms — FAIL**, 99.0 %, 31 leaks | **67.1 ms — PASS**, 100 %, 0 leaks | −98 % |

Peak connections 602 → **314**. Zero new `too many clients` on any service.

## Note for whoever reads this next

The shim lives in the container writable layer: it survives `docker restart`, is **wiped
by `docker compose up -d`**, and does not appear in `docker inspect`. Run
`bash _lib/pg-poolmax.sh status` before any sweep until the library change is deployed,
or a recreate will silently give back the largest win on this rig.
