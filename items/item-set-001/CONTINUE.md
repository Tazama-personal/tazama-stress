# item-set-001 — closed

Items 00–48. Three sessions of throughput work on a Tazama 3.0.0 deployment,
against a **mean**-latency SLA and a **single-typology** network map. Both of those
assumptions changed at the end, which is why this set is closed and
`item-set-002` starts fresh.

**Do not quote the throughput numbers in this set as current.** They were honestly
measured under conditions that no longer hold. What carries forward is the
mechanisms, the failures, and the harness.

---

## 1. What this set achieved, and why it does not transfer

| | |
|---|---|
| original baseline | 14 txn/s |
| end of session 2 | 84 txn/s, mean 104.6 ms |
| **peak certified here** | **96 txn/s**, worst-case mean 110.8 ms, 3/3 runs, 100 % completion |
| highest passing rate | 108 txn/s at 156.6 ms mean |

**Two changes at the end of session 3 invalidated all of it as a production figure:**

1. **The real network map has 31 typologies, not 1.** Imported from `frmscoe`
   `tms-configuration`: 31 typologies and 283 rule-instances against the single
   typology and 34 rule-instances every item here was measured on. The typology
   processor's cost went **24.8 → 140.7 CPU-ms/txn on identical code and identical
   rules**, purely from map shape. Throughput fell from 108 to **24 txn/s**.
   The platform is not typology-count neutral, and nothing in 48 items had tested it.
2. **The SLA became MAX round trip < 200 ms**, not mean. Re-scored against that
   gate, **no rate in this entire set qualifies** — including every certified run.
   The tail is 3–5× the mean everywhere.

---

## 2. Changes that were kept

### Bound the Postgres connection pool — the largest single win

`frms-coe-lib` built every pool as `new Pool(conf)` with no `max`, taking
node-postgres's default of **10 per pool**. A rule opens three pools, so 30 per
rule and ~990 across the 33-rule tier, before the core services and their worker
clusters. Peak *concurrent* use ever measured: **3–9**.

Sampling `pg_stat_activity` through a 72 txn/s ramp:

```
00:43:28 | 602 conns | 3 active | 581 idle | max_connections 600
```

Bounding each pool to 4, at unchanged `max_connections=600`:

| rate | before | after |
|---|---|---|
| 60 txn/s | 98.7 ms | **44.7 ms** |
| 72 txn/s | **3132 ms FAIL**, 31 lost verdicts | **67.1 ms PASS**, 0 lost |
| peak connections | 602 | **314** |

Committed: `frms-coe-lib` `feat/performance` `64c048f` (`getPoolMax()`, default 4,
`PG_POOL_MAX` override). **Live only as an in-container shim** — see §5.

### Index the network map in the typology processor

`ruleResultAggregation` walked every typology building a Set of its rules before
discarding those not containing the arriving rule — O(rules × typologies × rules)
per transaction. ~9.6k set insertions per transaction on the 31-typology map.
Now built once: a rule → typologies index, and an id|cfg → typology map replacing
a linear find that scaled with the square of the typology count.

| | before | after |
|---|---|---|
| TP CPU-ms/txn @ 48 txn/s | 273.8 | **118.1** |
| completion @ 48 txn/s | 31.6 % | 63.8 % |
| qualified (mean gate) | 0 | **24 txn/s** |

Committed: `typology-processor` `feat/performance` `5c20f24`, deployed as
`tazamaorg/typology-processor:3.0.0-idx`. Semantics deliberately identical.

### Named prepared statements (config, via shim)

Planning an unnamed rule query cost 1.63–1.84 ms against ~1.3 ms to execute it,
~34 times per transaction. Naming them: Postgres CPU-ms/txn **41.7 → 23.9** at
84 txn/s, 32 of 33 rules faster, core run queue at 108 txn/s **18 → 1**, and
108 txn/s went from failing to passing. Applied with `_lib/rule-pg-autoname.sh on`.

---

## 3. Changes that were reverted — do not re-attempt without reading why

| attempt | outcome |
|---|---|
| **TP SCARD gate on the fan-in** | Looked like a 28 % CPU win and certified clean at 108 txn/s. On the 31-typology map it **silently lost half of all verdicts** (21/40 complete). It was only ever correct for single-typology maps. Superseded by the index above. |
| **TMS batched writes** | `Promise.all` on two independent inserts. Three samples at 48 txn/s: 50.5 / 54.8 / 47.8 ms — inside run-to-run variance — while TMS CPU rose in both post-change runs. TMS is CPU-bound, not waiting on Postgres. |
| **TMS response `$ref` removal** | **Backfired: +48 % TMS CPU.** The schema is not waste — Fastify uses it to compile a **fast-json-stringify** serializer, 2–3× faster than `JSON.stringify`. Removing it forced the generic path. The right version is to stop echoing the transaction at all. |
| **`max_connections` 600 → 1000** | Wrong end of the problem: demand is unbounded, TP still logged 635 exhaustion errors, and the extra backends cost ~50 % more latency at every rate on 16 cores. |
| **`LOCAL_CACHE_ENABLED` on the rule tier** | Premise already true — all 33 rules already had it. Refuted in two minutes, no sweep spent. |
| **networkMap payload tax (as first assessed)** | Refuted on size against the *old* map (1498 bytes). Re-opened on the 31-typology map, where it is 12.5 KB and rides on all 101 messages per transaction. |
| *(earlier sessions)* | dropping near-dead indexes (noise); `structuredClone` memo (costs more than the decode); `NODE_ENV=production` on the core five (needs `REDIS_AUTH`); fire-and-forget ingestion (moves the metric's own start stamp). |

**Roughly half of everything tried was negative.** That is the expected rate and it
is only knowable because each change was measured alone.

---

## 4. Built but never deployed

| change | where |
|---|---|
| Evaluation rows store the network map's **identity**, not the document — measured at **2,220 of 2,685 bytes per row, 83 %** | `frms-coe-lib` `feat/performance`, uncommitted at close |
| TP sends TADProc a **slim map without rule lists** — TADProc never reads them; ~310 KB/txn of the measured 730 KB | `typology-processor` `feat/performance`, 35/35 tests pass |

Both target the same measured fact: **101 messages and 730 KB per transaction**,
averaging 7.23 KB, because a static configuration document rides on every hop.

---

## 5. Traps that cost real time here

1. **The two live fixes are in-container shims.** They survive `docker restart`,
   are **wiped by `docker compose up -d`**, and are invisible to `docker inspect`.
   Two containers silently lost the pool bound mid-session from deploy recreates.
   Run `_lib/pg-poolmax.sh status` and `_lib/rule-pg-autoname.sh status` before
   every sweep.
2. **A cold container costs about one run of signal.** Run 1 after every deploy
   reads worse than baseline; run 2 shows the truth. This nearly caused a genuine
   win to be reverted, and once produced a false correctness alarm (86.5 %
   completion, 533 orphaned keys — all of it cold-start).
3. **Data volume is a ratchet driven by measuring.** 348,949 → 429,289 pacs002
   rows in one session, +23 %. Identical configuration read 114.3 ms at 357k rows
   and 158.0 ms at 421k. **A control must be measured adjacent in time to its
   treatment**, never looked up from earlier in the session — that mistake produced
   a wrong "reverted, regression" verdict on prepared statements.
4. **CPU accounting cannot see queueing.** A change made every component faster
   (Postgres CPU −43 %, 32 of 33 rules quicker) and the metric still got worse,
   because the fan-out finishing sooner delivered a burstier fan-in. Read stage
   timings beside CPU.
5. **`too_many_clients` in `evidence/errors.txt` uses a 45-minute log window**, so
   it catches errors from previous runs. Confirm with `docker logs --since 10m`.
6. **`percentile_cont` returns double precision** and `round(double, int)` does not
   exist in Postgres — this silently produced empty per-rule evidence files.
7. **Utilisation must come from CPU-seconds**, not `cpu_ms_per_txn × rate`: the
   latter divides by *completed* transactions, so a run losing work reads above
   100 % as an artifact.

---

## 6. The diagnostic pattern that kept working

> **High latency + every stage small + nothing saturated ⇒ the cost is somewhere
> your instrumentation is not pointing.**

It found the APM agent in session 1 (971 ms round trip, stages summing to 212 ms,
nothing saturated → 35 ms once APM was off) and the connection pool in session 3
(3132 ms at 72 txn/s, host 69.8 % busy, run queue 1, nothing near its cap).

Its newest instance is unresolved and is where `item-set-002` begins: at 24–30
txn/s on the production map, latency goes 105 → 786 → 7,776 ms while **no service
exceeds 41 % of its assigned CPU and the host sits at 63 %**. That is a queue at a
serialisation point, and neither CPU nor stage timers have located it.
