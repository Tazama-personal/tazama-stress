# Tazama optimization changelog — what we changed and what it bought

One row per change, in the order applied. **All rows are now scored on one gate**:
average round trip < 200 ms with >= 99.9 % completion (the stated SLA). Items 00-07 were
originally scored on p95 and were restated on 2026-07-30 by re-analysis — see the note
under the scoreboard.

Metric throughout: **round trip = one transaction's TMS→TADP gap**
(`evaluation.written_at − pacs002.ingest_at`, both from the same PostgreSQL clock, so no
host clock skew). Completion = evaluations ÷ pacs.002 submitted.

Hardware: `10.10.80.32` core and `10.10.80.34` postgres, both **16 vCPU / 31 GiB**
(resized externally mid-exercise, from 8 vCPU). `10.10.80.41` APM: 6 vCPU / 7 GiB,
never resized.

---

## Scoreboard

| # | change | verdict | qualified | what it bought |
|---|---|---|---|---|
| 00 | *(baseline, no change)* | — | **14** | reference point, at ~3 k rows of history |
| 01 | TP `MAX_CPU` 2 → 8 | ✅ **big** | **30** | 14 → 30 txn/s. TP was pegged at 231–252 % of its 200 % cap at only 10 txn/s |
| 02 | NATS `-DVV` → `-m 8222` | ✅ **big** | **42** | 30 → 42 txn/s; RT p95 at 8 txn/s 119 → 76 ms. Also made `/varz` + slow-consumer counters readable for the first time |
| 03 | ED/TADP `MAX_CPU` 1 → 4 | ❌ **artifact** | 8 | Looked like a regression. Bisect disproved it — the real cause was accumulated data + the 074/075 scans, not this change |
| 04 | Expression indexes on `pacs008` JSONB paths (rules 074/075) | ✅ **big** | 8 | Σ34-rule CPU **799 → 109 ms**; the query itself **124 → 0.186 ms (667×)**, 4 153 buffer pages → 3. Removed the only per-rule outliers |
| 05 | ED/TADP `MAX_CPU` 1 → 4, retried post-index | ➖ none | 8 | No effect. TP's latency is 34 sequential Valkey round trips (I/O wait); more workers cannot shorten that |
| 06 | TP `LOCAL_CACHE_ENABLED` → true | ✅ **big** | **30** | Typology p95 **2 455 → 7.0 ms (350×)**. RT p50 went *flat* at 57–58 ms from 8→30 txn/s — the signature of an unqueued pipeline |
| 07 | `max_connections` 200 → 600 | ✅ | 0 | Bought **correctness, not speed**: lossless 30 → **108 txn/s**, zero `too many clients`. Qualified reads 0 because its lowest tested rate was 24 txn/s, already over the gate pre-APM-fix |
| 08 | `APM_ACTIVE` → false on TP/ED/TADP/EF/admin | ✅ **biggest** | **48** | RT at 24 txn/s **971 → 35 ms (28×)**. Removed the 78 % of round trip that was unattributed to any measured stage |
| 09 | *(no change — max-TPS search)* | — | **84** | Best figure achieved. 100 % completion; lossless to 108 txn/s |
| 10 | `LOCAL_CACHE_ENABLED` → true on ED/TADP/EF | ❌ **reverted** | 48 | Worse: 72 txn/s went 96.5 → 213 ms. The identical fix that won on TP does not generalise |
| 11 | revert #10 → final config | — | **72** | **72 is the reproducible figure** (2 of 3 runs); 84 is best-observed, not repeatable |
| 12 | index `account_holder (destination, tenantid)` | ❌ **mis-attributed, dropped** | 60 | The 248× EXPLAIN was real but measured a query **no rule issues**. `pg_stat_user_indexes`: my index **1 scan** vs `account_holder_pkey` **575 941**. Rules 083/084 bind `accounts.source`, the *leading* PK column. Dropped in item-14 |
| **13** | *(no system change — workload switched to `--hot-accounts 50`)* | ⚠️ **invalidates items 00–12** | **0** | **192 365 of our accounts had exactly 1 transaction.** With realistic history every earlier number is optimistic by ~30×: 12 txn/s went 36 → **1 147 ms**, completion 77.6 %, 1 178 leaked sets. rule-007 alone = **1 942 ms avg**, ~94 % of rule CPU |
| **14** | index the JSONB `EndToEndId` path rule-007 scans | ✅ **biggest on realistic data** | **60** | Query **273 ms → 0.121 ms**, 25 615 buffers → **3**. On the realistic workload: 24 txn/s **18 194 → 36.9 ms (493×)**, 48 txn/s **62 983 → 52.4 ms (1 202×)**, completion **77.6 → 100 %**, leaks **1 178 → 0** |

| 15 | PG planner: `effective_cache_size` 4→24 GB, `random_page_cost` 4→1.1 | ✅ modest | **60** | Lossless extended **60 → 84 txn/s**; at 60 txn/s mean **190.3 → 82.5 ms**. Whole DB (1.2 GB) already fits in `shared_buffers`, but the planner was told cache was tiny and random reads expensive — biasing it toward the seq scans we spent items 04/12/14 fixing one at a time |

| 16 | 2nd rule shard on `.34` (33 more rule procs, shared `FUNCTION_NAME`) | ❌ **reverted** | 0 | Sharding verified correct (71.0 msgs/txn unchanged, ratio 1.00, 400/400) and it did free `.32` (idle **14 → 41 %**). But 60 txn/s went **82.5 → 247.7 ms** with completion 100 → 97.7 %: every rule message now costs 2 cross-host NATS hops, and 66 procs × 3 pools × 10 ≈ 1 980 potential connections vs 600 |

| 17 | *(no change — 3 × 45 s certification repeats)* | ⚠️ **corrects the headline** | **48** | 48 txn/s passed **3 of 3** (means 115.6 / 84.1 / 180.0 ms, 100 % completion). 60 txn/s **failed 3 of 3** (284 / 2 487 / 6 151 ms). The 60 figure was a single-30 s-sample artifact |

**CERTIFIED: 48 txn/s on the realistic workload** (3/3 repeats, 45 s each, 100 % completion).
**Best configuration = item-15.** Lossless to 84 txn/s — loss is not the limit, latency is.

> The previously quoted 60 did not survive repetition. Lengthening the sample from 30 s to
> 45 s broke it three times over, so **even 48 may be optimistic** — a 5-minute soak could
> pull it lower. Quote 48 with that caveat.
**Net on the synthetic (random-account) workload: 14 → 84 txn/s (6×); 72 reproducible.**

> ⚠️ **Items 00–12 measured the wrong workload.** They used a fresh random account per
> transaction, so per-account history was ~1 row and the rules — this platform's dominant
> cost — had nothing to scan. **Quote the hot-account figure (60 txn/s), not 72–84.**
> item-13 documents the discovery; item-14 is the fix that made 60 possible.

> **⚠ Restated 2026-07-30 — the earlier headline was wrong.** Items 00–07 have now been
> re-analysed on the mean gate, so the whole table is finally comparable on one definition.
> The baseline moved 8 → **14**, item-01 24 → **30**, item-02 30 → **42**. The "+950 %" I
> quoted earlier was an artifact of mixing a p95 gate with a mean gate. **The honest figure
> is +500 % (6×).** No re-measurement was needed — all raw evidence CSVs were retained, so
> this was pure re-analysis via `_lib/analyze-sweep.py`.

---

## What actually mattered, ranked

0. **Index the JSONB path rule-007 scans (item-14)** — up to **1 202×** at matched rate on
   the *realistic* workload. The largest win of the exercise, and it was invisible until the
   workload was made realistic.
1. **`APM_ACTIVE=false` on the hot path** — 28× at matched rate on the synthetic workload.
2. **TP `MAX_CPU` 2 → 8** — 3×. TP was genuinely CPU-saturated.
3. **TP `LOCAL_CACHE_ENABLED=true`** — 350× on the typology stage; removed ~34 uncached config SELECTs per transaction.
4. **JSONB expression indexes for rules 074/075** — 667× on that query; eliminated the only per-rule outliers.
5. **NATS `-DVV` removal** — ~0.75 core reclaimed, plus it unlocked broker observability.
6. **`max_connections` 200 → 600** — bought *correctness* (completion), not speed.

## What did not work, and why that's useful

- **ED/TADP `MAX_CPU`** (tried twice, items 03 and 05). Those services were never at their cap once measured properly. Adding workers cannot shorten I/O wait.
- **`LOCAL_CACHE_ENABLED` on ED/TADP/EF** (item 10). The identical change was a huge win on TP and a regression here. Reverted.
- **`NODE_ENV=production`** — deliberately skipped. Env files set `LOG_LEVEL='info'` and docker-compose leaves a trailing quote, so containers see `LOG_LEVEL=info"`, which matches no case in the logger's `switch` and falls through to `default: break`. **Logging is already no-op platform-wide.** Production mode would buy nothing, and "fixing" the quote would *add* cost. (`requireAuth` does not exist in this `frms-coe-lib` version, so the earlier concern about breaking unauthenticated ingest was unfounded.)

---

## ⚠ Known problems with these numbers

**1. The gate changed mid-exercise — RESOLVED 2026-07-30.** Items 00–07 were originally
scored on p95 < 200 ms and items 08+ on mean < 200 ms, which made the column incomparable.
All items have now been restated on the mean gate by re-running `_lib/analyze-sweep.py`
over the retained evidence — no re-measurement was needed. The scoreboard above is
internally consistent. (The headline moved from a bogus "+950 %" to an honest **+500 %**.)

**2. Data volume grew throughout** — ~3 k rows at item 00 to **96 657** by item 12 — a 32× increase. Rule cost
is history-sensitive, so later items were measured on a harder system. This biases the
progression *downward*, meaning the real gain is larger than the table shows — but it also
means item-to-item deltas are not clean. Row count is recorded in each `metrics.json`
(`pacs002_rows_before`).

**3. Near the knee, results are bimodal and vary 5–50×.** Same 72 txn/s measured
96.5 / 213 / 113 / 341.9 ms across four sweeps; 84 txn/s measured 118 / 6 612 / 2 445 ms. A single
30-second sample finds a knee but cannot certify a rate.

**4. Two measurements were contaminated and are marked as such.** Item 02 (a TMS image
change landed mid-sweep, applied outside this exercise) and the first item-10 run (I
started a sweep 45 s after a 96 txn/s probe, while thousands of transactions were still
draining — re-run clean, kept as `evidence-CONTAMINATED/`).

**5. All runs used fresh random debtors**, so history-scanning rules took their cheapest
path. A `--hot-accounts` run is the production analogue and will be slower.

---

## Final configuration in place

| setting | value | from |
|---|---|---|
| TP `MAX_CPU` | 8 | item 01 |
| ED / TADP `MAX_CPU` | 4 | item 05 (no measured benefit; left in place) |
| TMS `MAX_CPU` | 2, image `3.0.0-optimized` | external |
| NATS command | `["-m","8222"]` | item 02 |
| `max_connections` | 600 | item 07 |
| `shared_buffers` | 4 GB | external |
| TP `LOCAL_CACHE_ENABLED` | **true** | item 06 |
| ED / TADP / EF `LOCAL_CACHE_ENABLED` | false | item 10 reverted |
| `APM_ACTIVE` | **false everywhere on the transaction path** | item 08 |
| `pacs008` expression indexes | present | item 04 |
| `idx_pacs008_jsonb_e2eid` (rule-007) | present | item 14 |
| dropped: `idx_ah_destination_tenant`, `idx_pacs008_dc_cdtracctid` | unused | item 14 |
| `effective_cache_size` 24 GB, `random_page_cost` 1.1 | planner | item 15 |
| `NODE_ENV` | `dev` (deliberate — see above) | — |
| round-trip instrumentation | `pacs002.ingest_at`, `pacs008.ingest_at`, `evaluation.written_at` | item 00 |

## Where the time goes now (96 txn/s)

| service | CPU | cap |
|---|---|---|
| 33 rule containers combined | **~560 %** | — |
| typology-processor | 235–322 % | 800 % |
| event-director | 69–102 % | 400 % |
| tms-service | 61–66 % | 200 % |
| nats | 50–54 % | — |
| valkey | 24–25 % | — |
| postgres (on .34) | 243 % | host 81 % idle |

Host `.32`: **14 % idle, run queue 75.** No single service at its worker cap — the
16 vCPU host is simply full. **Going higher requires less CPU per transaction, not more
workers.**

Per-transaction stage times: Σ34 rules 143–163 ms · typology 7–40 ms · TADProc 6–40 ms ·
data prep 3–7 ms · event director 0.5 ms. Rules are now flat (top rule 6.0 ms, no
outliers), so there is no single rule left to win big on — the remaining cost is spread.

---

## Session 2 — 2026-07-30 — 48 → 84 txn/s certified

Full detail in `../OPTIMIZATION-PLAN.md`. Gate unchanged: mean round trip < 200 ms, completion ≥ 99.9 %.

| item | change | verdict | qualified TPS | rows |
|---|---|---|---|---|
| 18 | Load generator moved `.34` → `.41`; `sweep.sh` gained `LGHOST` | ✅ keep | 48 (control) | 149 k |
| 19 | `NODE_ENV=production` on the 33 rules | ✅ keep | **60** | 156 k |
| 20 | `LOG_LEVEL=error` on all 6 txn-path env files | ✅ keep | **72** | 162 k |
| 21 | Ceiling probe 72/84/96 | — | 84 | 170 k |
| 22 | Certification ×3 at 72/84 | ✅ pass 3/3 | 84 @ 162.9 ms | 181–196 k |
| 23 | Postgres `jit=off` | ✅ keep | 84 @ 99.6 ms | 203 k |
| 24 | Valkey `--loglevel verbose` → `notice` | ✅ keep | (false negative first) | 216 k |
| 25 | Valkey re-check, warm cache, 84 anchor | ✅ confirms 24 | 96 @ 120.3 ms (single) | 225 k |
| 26 | Certification ×3 at 96 | ❌ **fail 3/3** | 222 / 235 / 208 ms | 233–252 k |
| 27 | **Final certification ×3 at 84/90** | ✅ **pass 3/3** | **84 @ 104.6 ms worst** | 261–277 k |

**`LOG_LEVEL=error` was the biggest single win (48 → 72).** `FAILURES.md`'s claim that logging was
already a no-op platform-wide is **wrong** — the trailing-quote theory does not hold on the live
containers, `LOG_LEVEL=info` is clean, and `NODE_ENV=dev` bound the logger to synchronous `console`.
`rule-executer` logs on every rule invocation → 66 blocking writes/txn in the rule tier alone.

**Rolled back:** `NODE_ENV=production` on TMS/ED/TP/TADP/EF — production makes `REDIS_AUTH` required
and Valkey has no password, so workers threw and `ef` crashlooped. Rules kept it; `LOG_LEVEL=error`
reached the core services without needing auth.

**Not quoted:** 96 (failed 3/3) and 90 (bimodal, 2 of 3 pass, 1 at 1 080 ms).

**Investigated and rejected:** Valkey auto-pipelining (`NEXT.md` #4) — genuinely missing on the
standalone client, but ioredis auto-pipelining does not batch `MULTI`, and TP's fan-in is
`multi().sadd().smembersBuffer().exec()`. Saved a pointless image rebuild.

**Re-scoped:** TMS fire-and-forget. TMS runs at 32–44 % of a 200 % cap and is not the constraint;
more importantly `saveTransactionHistory` is what stamps `pacs002.ingest_at`, the *start* of the
metric — acking earlier moves the clock start later, so the number could improve while real latency
worsens. It also removes backpressure under an open-loop generator.
