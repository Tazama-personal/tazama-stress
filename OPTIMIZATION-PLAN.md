# Optimization plan & tracker

Goal: **raise max TPS while holding mean TMS→TADProc round trip < 200 ms** and completion ≥ 99.9 %.

Read `CONTINUE.md` first for the rig, the metric, and the traps. This file tracks the *current*
push and is updated as each step lands.

Started: 2026-07-30.

---

## ✅ FINAL: 84 transactions/second certified, worst-case mean 104.6 ms, 100 % completion

`item-27-final-certify` — 3 × 45 s repeats on the **final** config at the **current** data volume,
worst case taken, per `CONTINUE.md` §4:

| run | 84 txn/s | 90 txn/s | completion | pacs002 rows |
|---|---|---|---|---|
| 1 | **86.5 ms** | 1 079.6 ms ❌ | 100 % | 261 397 |
| 2 | **104.6 ms** | 139.4 ms | 100 % | 269 347 |
| 3 | **93.7 ms** | 137.2 ms | 100 % | 277 297 |

**Worst case at 84 = 104.6 ms** against a 200 ms gate — nearly 2× headroom on the mean. Lossless
throughout, and each run sat on a larger dataset than the last, so this is conservative.

### 48 → 84 txn/s (+75 %), entirely from configuration. No hardware changed.

**90 is NOT certified.** It is textbook bimodal: two runs would have passed (139.4, 137.2 ms) and
one blew out to 1 079.6 ms. This is exactly the trap that turned an earlier "60" into 48. The knee
sits between 84 and 90, and crossing it needs a real reduction in per-transaction cost (code), not
more configuration.

### Superseded intermediate certification (kept for the record)

`item-22-certify` certified 84 at worst-case **162.9 ms** on 181–195 k rows, *before* `jit=off` and
the Valkey log-level change. The final run measures **104.6 ms worst case on 261–277 k rows** —
better latency on ~40 % more data. Those last two changes did not unlock a higher *rate*, but they
materially widened the margin at 84.

---

## Reference point (today, on the current data volume)

Everything below is measured against this, not against the older certified numbers — the
database has grown to **149 423 pacs002 rows** (certification was at ~96 k) and rule cost is
history-sensitive, so older figures sit on an easier system.

`item-18-loadgen-on-jump` — config unchanged, load generated from `.41`:

| rate | mean RT | completion | verdict |
|---|---|---|---|
| 36 | 49.9 ms | 100 % | ✅ |
| 48 | **101.3 ms** | 100 % | ✅ **qualified** |
| 60 | 21 754 ms | 100 % | ❌ collapse |

Lossless at every rate — **the wall is latency, not loss.** `typology_p95` goes 7.1 → 3 476 ms
between 48 and 60, so TP is where the collapse expresses itself.

---

## Step 0 — load generator moved off the database host ✅ DONE

`.34` (Postgres) was generating the load *and* holding the database whose clock defines the
metric. Moved to `.41`, which is idle and slightly closer to the SUT.

| host | RTT to core | role |
|---|---|---|
| `.34` pg | 0.579 ms | database — was also generating load |
| `.41` jump | **0.468 ms** | idle, 6 vCPU, load 0.03 |

`sweep.sh` / `recollect.sh` now take `LGHOST` (default `jump`) separately from `PG`, and record
`loadgen_host` in `evidence/state.txt`. Control sweep reproduced the qualified 48, so the move
is neutral-to-positive and does not invalidate prior comparisons.

Also hardened: the sweep now deletes stale `runs/rate_*.json` before running. Previously a
failed rate stage would have let the collector silently harvest an *earlier run's* file and
report it as this run's result.

---

## Step 1 — `NODE_ENV=production` 🔄 IN PROGRESS

**The old notes said this buys nothing. That justification is stale and wrong.**

`FAILURES.md` claimed env files write `LOG_LEVEL='info'` and compose leaves a trailing quote, so
containers see `LOG_LEVEL=info"`, matching no case in the logger `switch` — making logging a
platform-wide no-op. Verified today on the live containers:

```
'LOG_LEVEL=info'      <- clean. compose DOES strip the quotes.
'NODE_ENV=dev'
```

So `case 'info'` **matches**, `this.log` is a live function, and `nodeEnv === 'dev'` binds the
logger to **synchronous `console`** (`frms-coe-lib/src/services/logger.ts:114`). Production mode
switches it to pino (async, buffered via sonic-boom).

How much is on the hot path:

- `rule-executer/src/controllers/execute.ts:20,41` — logs **on every rule invocation**, so
  33 rules × 2 = **66 sync console writes per transaction** in the rule tier alone.
- TP logs per message → another ~34/txn.
- Container log sizes on `.32`: **TP 2.3 GB, ED 1.1 GB, TMS 660 MB — 13 GB total**, `json-file`
  driver, **no rotation**.

At 48 txn/s that is roughly **4 800 blocking `write()` calls/sec**, each preceded by
`util.inspect` object formatting, spread across a host that is only 14 % idle. This is the §9
signature: real cost that none of the `prcgTm` instrumentation measures.

**Safety checks done before flipping it:**

- `NODE_ENV` is **unquoted** in all 17 env files, so no `production"` corruption. This matters —
  `processor.config.ts:46` *throws* on any value that isn't `dev`/`production`/`test`.
- **No `ELASTIC_HOST` is set on any txn-path service.** So `pinoStream()` returns `undefined` and
  pino writes to stdout only. Production mode will **not** start shipping logs to `.41` — this
  was the one way it could have become an APM-style disaster.

Files to change (6 cover the whole path; all 33 rules share one):
`tms.env`, `ed.env`, `tp.env`, `tadp.env`, `event-flow.env`, `rule-executer.env`.

### ⚠️ Blocker found: production mode requires `REDIS_AUTH`, and Valkey has no password

Flipping all 6 files broke the five cache-using services. `CreateStorageManager(..., requireAuth)`
is called with `true` under production, and `validateRedisConfig` then makes `REDIS_AUTH`
**required** (`redis.config.ts:22`). On this deployment:

- `REDIS_AUTH=` — **set but empty**, so `validateEnvVar` throws.
- Valkey `CONFIG GET requirepass` → **empty**. There is genuinely no password to supply.

Result: TMS/ED/TP/TADP workers threw `Environment variable REDIS_AUTH is not defined` and `ef`
crashlooped 13 times. Postgres creds were fine (`_PASSWORD=unused`, `_USER=postgres` — non-empty,
so they satisfy `requireAuth`). **Only Redis blocks it.**

The 33 rules are **unaffected** — `rule-executer.env` contains no `REDIS_AUTH` at all; the rule
tier only opens the three Postgres DBs. Verified: rule-074 started clean with `"env":"production"`.

**Resolution taken:** production on the rule tier, `dev` retained on the five core services.
That is where most of the logging is anyway — the rule tier is ~8.25 GB of the 13 GB and 66 of
the ~100 log writes per transaction. Stack verified healthy: 44 up, 0 `REDIS_AUTH` errors.

To get production on the core services later, Valkey needs a real password (`--requirepass` in
`docker-compose.base.infrastructure.yaml` plus `REDIS_AUTH` in **all 7** env files that reference
it — `admin`, `batch-ppa`, `ed`, `event-flow`, `tadp`, `tms`, `tp` — or the non-production ones
break when Valkey starts demanding auth). **Step 4 reaches the same goal without any of this.**

### Result: `item-19-rules-node-production` — qualified TPS **48 → 60** ✅

| rate | item-18 all-dev | item-19 rules-production |
|---|---|---|
| 36 | 49.9 ms | 115.2 ms ⚠️ non-monotonic |
| 48 | 101.3 ms | **43.9 ms** |
| 60 | **21 754 ms** ❌ | **101.3 ms** ✅ |

The 60 txn/s collapse is **gone**: 21 754 → 101.3 ms, a **215×** reduction, measured on a
*harder* system (155 905 rows vs 149 423). 100 % completion throughout.

Caveat: the 36 row is worse than the 48 row, which is non-monotonic and is the bimodality trap
(#2). The 36 stage ran first, right after container recreation, so it is most likely cold-start.
It does not affect the qualified rate but **60 still needs 3-run certification before quoting.**

---

## Step 2 — profile before changing architecture 📋 QUEUED

Establish *where* the time goes at 48 (healthy) and 60 (collapsed), so later changes are aimed
rather than guessed.

| dimension | how |
|---|---|
| TMS HTTP latency | already captured — `ingest_p2_ms` in the sweep summary |
| NATS publish time | `/varz` on `:18222`, `slow_consumers`, in/out msg rates |
| per-service processing | `prcgTm*` per stage, already in `metrics.json` |
| per-rule cost | the `jsonb_array_elements` query in `CONTINUE.md` §8 |
| DB writes | `pg_stat_statements` (needs a restart to preload) |
| CPU / run queue | host `vmstat`, `mpstat`, per-container `docker stats` vs `MAX_CPU×100 %` |
| memory | host level — **`docker stats` limits are wrong on these hosts** (trap #9) |
| network | interface counters on `.32`; cross-host hops matter (item 16 lost on this) |
| disk I/O | `iostat` — expected to be dominated by container logging, see Step 1 |

Known from prior work, to re-confirm rather than rediscover: `.32` at 14 % idle with run queue
75; `.34` 81 % idle; per-txn Σ34 rules ≈ 172.7 ms.

### ✅ Profile taken during `item-19` (5 s `vmstat`, 20 s container stats)

**`.32` core — CPU-bound, nothing else close:**

| metric | value | reading |
|---|---|---|
| idle under load | 23–39 %, min **14 %** | CPU is the constraint |
| user / system | **us 36–54 % / sy 18–29 %** | see below |
| run queue | spikes to **53** | deep runnable backlog |
| I/O wait | **0 %** throughout | disk is *not* blocking |
| swap in/out | 0 / 0 | no memory pressure |
| free memory | ~19 GB of 31 GB | memory is not a constraint |

**The 18–29 % system time is the most actionable number here.** That is kernel time — syscalls,
i.e. `write()`, epoll, network. On a 16-vCPU box, ~24 % system time is roughly **3.8 cores spent
in the kernel**. Heavy synchronous logging plus NATS traffic is exactly what produces it, and it
is invisible to every `prcgTm` stage counter.

**Per-container CPU at peak** (read against each service's `MAX_CPU × 100 %` cap):

| container | CPU | cap | at cap? |
|---|---|---|---|
| **tp** | **174–183 %** | 800 % | no — 23 % |
| ed | 47–52 % | 400 % | no |
| nats | 32–35 % | — | — |
| tms | 32–44 % | 200 % | no |
| tadp | 21–26 % | 400 % | no |
| valkey | 17–22 % | — | — |
| each rule | 12–18 % | — | ×33 ≈ **500 % combined** |

Total ≈ 850 % of 1 600 % available. **No single service is at its worker cap, the host has idle
CPU, and latency still collapses.** That is a queueing/serialization signature, not a capacity
one — consistent with TP's 34 *sequential* Valkey round trips per transaction. TP is both the
largest single consumer (3.5× the next service) and the stage that blew up in item-18.

**`.34` postgres — not the bottleneck, at all:**

| metric | value |
|---|---|
| idle at peak | **77–81 %** |
| I/O wait | 0–1 % |
| connections in use | **145 of 600** peak, 10–12 at rest |

> **This matters for Step 3.** The instinct that "the database is usually the real bottleneck"
> does **not** hold on this deployment — `.34` is ~80 % idle while `.32` is at 14 %. Database work
> is still worth reducing, but only because it burns `.32`'s CPU in the *rule containers* (client
> side) and because query *planning* burns Postgres CPU. Adding DB capacity would buy nothing.

---

## Step 3 — database 📋 QUEUED

`.34` measured 81 % idle, so the DB is **not** the throughput wall — but per-query *planning* is
a confirmed CPU cost inside it.

- **Missing indexes** — `event_history.account_holder` shows 26 661 seq scans /
  1 029 181 tuples on a 32 798-row table. Identify the caller, then index.
- **Repeated queries / planning** — confirmed: unnamed statements re-plan every call at
  **1.63–1.84 ms planning vs ~1.3 ms execution**. 32 of 33 rules are unnamed. At 48 txn/s ×
  34 rules ≈ 1 630 queries/s that is ~260 % of a CPU on planning alone. → Step 6.
- **Synchronous writes** — check `synchronous_commit`; a candidate, quantify first.
- **Connection pool** — `max_connections=600` on 16 cores carries real snapshot/context-switch
  overhead. PgBouncer would let it drop, but **transaction-mode pooling breaks named prepared
  statements**, so it must be sequenced *after* Step 6.
- **`pg_stat_statements`** — replaces inference with a ranked list. Needs a Postgres restart.

⚠️ **Do not "clean the database" to get a better number.** Per-account history *is* the dominant
cost; deleting it removes the workload rather than the bottleneck, and would reproduce the
~30× optimistic error that hid the real constraint for 12 items. Keep volume **fixed and
recorded** (`pacs002_rows_before`) so runs stay comparable, and use `VACUUM (ANALYZE)` for
genuine maintenance.

---

## Step 4 — `LOG_LEVEL=error` ✅ DONE — qualified TPS **60 → 72**

Applied to all 6 txn-path env files, all 44 containers recreated, stack healthy.

`item-20-log-level-error`, on 162 387 rows:

| rate | mean RT | p50 | p95 | completion |
|---|---|---|---|---|
| 48 | 128.7 ms ⚠️ | 48.2 | 759.9 | 100 % |
| 60 | **58.2 ms** | 35.4 | 122.5 | 100 % |
| 72 | **88.0 ms** ✅ | 46.0 | 286.5 | 100 % |

**Qualified TPS = 72** at 88.0 ms mean, 100 % completion.

This reaches the core services (TMS/ED/TP/TADP/EF) that Step 1 could not, because it needs no
Valkey auth — it works at `NODE_ENV=dev` by making the log functions themselves no-ops.

On the mechanism, honestly: `sy` went 23.1 % → 21.0 % while throughput rose 20 %, so system time
*per transaction* fell. But item-19 and item-20 swept different rate ranges (36/48/60 vs
48/60/72), so this is **suggestive, not a controlled comparison.** The latency result is the solid
evidence; the syscall attribution is inference.

**Trade-off accepted:** `case 'error'` also makes `this.warn` a no-op, so warnings are lost.
`error` and `fatal` still report. Fine for benchmarking; revisit for production posture.

### ⚠️ Methodology finding: the first rate stage of every sweep is degraded

In both item-19 and item-20 the **first** stage was the worst and broke monotonicity:

| run | first stage | next stage |
|---|---|---|
| item-19 | 36 → 115.2 ms | 48 → 43.9 ms |
| item-20 | 48 → 128.7 ms | 60 → 58.2 ms |

The sweep's warm-up is `--rate 1 --duration 2` (≈2 transactions), which is not enough to warm 44
containers' JIT, connection pools and caches after a recreate. It does not change the qualified
rate (the higher stages pass), but it makes the first stage's number meaningless and would
corrupt any run whose *lowest* rate is the one being certified.

**Fix:** lengthen the warm-up, or discard the first stage. Not yet applied.

Related and independent: the `json-file` driver has **no rotation** (13 GB accumulated). Adding
`max-size`/`max-file`, or switching to the `local` driver, cuts write amplification.

---

## Step 4-note — original `LOG_LEVEL=error` rationale

Strictly stronger than Step 1 for throughput. At `case 'error'` the constructor assigns **only**
`this.error`; `log`/`debug`/`trace`/`warn` stay `() => null`. That removes the ~4 800 writes/sec
entirely instead of making them cheaper, while still surfacing errors.

Measure separately from Step 1 so the two are attributable. Trade-off is observability, so it is
a deliberate choice, not a default.

Related and independent: the `json-file` driver has **no rotation** (13 GB accumulated). Adding
`max-size`/`max-file`, or switching to the `local` driver, cuts write amplification.

---

## Step 3 findings — database ✅ PROFILED

`synchronous_commit=on`, `wal_compression=off`, `jit=**on**`, `shared_preload_libraries` empty.

**`jit=on` is a genuine suspect and is nearly free to test.** This workload is ~1 630 tiny
queries/sec. JIT compilation is charged during *planning*, and on short OLTP queries it routinely
costs more than it saves. This compounds the already-confirmed finding that planning
(1.63–1.84 ms) exceeds execution (~1.3 ms). `SET jit = off` is one line and reversible.

Sequential scans (⚠️ **cumulative since last stats reset — mostly historical, see below**):

| db.table | rows | seq_scan | seq_tup_read | idx_scan |
|---|---|---|---|---|
| raw_history.**pacs008** | 181 849 | 120 349 | **1 067 100 124** | 1 442 034 |
| event_history.account_holder | 191 503 | 26 666 | 1 382 781 | 929 554 |
| event_history.transaction | 362 810 | 3 992 | 1 642 467 | 59 453 555 |

The pacs008 number looks alarming but the indexes **are** being used now — `pacs008_pkey`
911 689 scans, `idx_pacs008_dc_dbtracctid` 349 657, `idx_pacs008_jsonb_e2eid` 164 058. These
counters accumulate since the last reset, so they span the period *before* the rule-007/074/075
index fixes landed. **Attributing them to the current config would be wrong.**

- [ ] `pg_stat_statements_reset()` + `pg_stat_reset()`, then one clean sweep, to get *current*
      seq-scan and per-query attribution. This is the correct next DB step.
- [ ] `account_holder` still worth chasing — it has a genuine 26 k seq scans and NEXT.md #2
      flagged it independently.

Note `max_connections=600` but peak usage measured **145**, and 10–12 at rest. The pool is not a
limit; PgBouncer would reduce backend overhead, not remove a constraint.

---

## Step 5 — TMS fire-and-forget + batching ⚠️ RE-SCOPED AFTER PROFILING

Source is at `FST-performance/tazama-lf/tms-service` (v4.0.0; deployed is `3.0.0-optimized`).

**Two findings that change the expected value of this step:**

**1. TMS is not saturated.** Profiled at **32–44 % CPU against a 200 % cap** (`MAX_CPU=2`), while
TP runs at **297 %**. TMS is not the constraint.

**2. Fire-and-forget will not improve the SLA metric, and could disguise a regression.**
`Pacs002Handler` (`app.controller.ts`) does `await handlePacs002(request)` *then* replies. Inside,
`handlePacs002` awaits the redis `getBuffer`, `saveTransactionHistory` (**this is the insert that
stamps `pacs002.ingest_at`**), the NATS publish, and `saveTransactionDetails`.

Our metric is `evaluation.written_at − pacs002.ingest_at`. Acking the caller earlier does not move
`ingest_at` earlier — it moves it **later**, because the insert then happens after the ack, off
the request path. So fire-and-forget would:

- clearly improve **client-observed** latency (`ingest_p2_ms`),
- leave the measured round trip unchanged **or make the number look better while true end-to-end
  latency gets worse**, since the clock now starts later.

It also removes backpressure. With an **open-loop** generator and no backpressure, the internal
queue grows without bound at overload instead of pushing back — trading a visible latency failure
for an invisible queue.

**3. Batching is already partly done.** `handlePacs008`/`handlePain001` already wrap their
inserts in `Promise.all` (`logic.service.ts:184-195, 320-372`) — the per-transaction queries run
concurrently, not serially. Further batching means coalescing *across* requests (a micro-batch
queue), which is a much larger change for a service that isn't saturated.

**Recommendation:** do this for the client-latency benefit if that's a product goal, but not as a
throughput lever — the profile says it will not move the 200 ms gate. Higher-yield work is TP
(Step 8) and prepared statements (Step 6). Awaiting your call before building the branch.

On branch **`paysys-optimize`**, built as a custom image and deployed (proven possible —
`tms-service:3.0.0-optimized` already exists).

- **Fire-and-forget HTTP** — ack the caller before the downstream publish completes. Note this
  changes the metric's meaning: round trip is measured from `pacs002.ingest_at`, so if TMS acks
  *before* inserting, it shifts what is being measured. Must be handled explicitly, not silently.
- **Batch the TMS queries** — inspect what TMS issues per transaction and coalesce.

Caveat to respect: TMS is currently at `MAX_CPU=2` and was **not** measured as saturated, so
gains here are unproven. Profile (Step 2) before investing in the rebuild.

---

## Step 6 — named prepared statements in the rules 📋 QUEUED

The highest-value *confirmed* item, from `CONTINUE.md` §6.

| | planning | execution |
|---|---|---|
| unnamed (re-plans every call) | **1.63–1.84 ms** | ~1.3 ms |
| prepared (plan cached) | **0.15–0.20 ms** | ~1.3 ms |

Add `name:` to each rule's query object, as `rule-011`'s deployed fork already does. Mechanical —
the SQL is a module-level constant in nearly every rule. Two exceptions: `rule-008` mutates
`query.text` with a conditional `LIMIT`, `rule-078` switches text on `process.env.QUOTING`.

Approach: rebuild **one** rule, measure via its `prcgTm`, then decide on the other 31.

> Already tested, does **not** work: dropping near-dead indexes to cut planner work
> (1.75 → 1.70 ms, noise). Planning cost is inherent to query complexity, not index count.

---

## Step 7 — more vCPU on `.32` 📋 QUEUED (cheapest certain win)

`.32` at **14 % idle with run queue 75**, load spread across all 44 containers with **no single
service at its worker cap**. A genuine CPU wall. `.34` is 81 % idle and needs nothing.

---

## Step 9 — `jit=off` ✅ KEEP — 84 at 99.6 ms, 96 within reach

```sql
ALTER SYSTEM SET jit = off;  SELECT pg_reload_conf();   -- no restart needed, instantly reversible
```

Rationale: ~1 630 tiny queries/sec, and JIT compilation is charged during **planning** — which was
already measured at 1.63–1.84 ms against ~1.3 ms execution. JIT on short OLTP queries routinely
costs more than it saves.

`item-23-jit-off`, on **202 897 rows** (harder than the 181–195 k of certification):

| rate | mean | p95 | completion |
|---|---|---|---|
| 84 | **99.6 ms** | 258.1 | 100 % |
| 96 | 208.7 ms | 1 166.2 | 100 % |
| 108 | 6 145.7 ms | 11 531 | 100 % |

84 went from a 162.9 ms worst case to **99.6 ms on a larger dataset**. Stages are also monotonic
again (84 < 96 < 108), confirming the warm-up fix worked.

⚠️ **Attribution caveat:** `jit=off` and the warm-up fix landed in the same run, so the 84
improvement cannot be split between them. Both are kept — one is a system change, one is a
measurement correction — but neither is individually quantified.

---

## Step 10 — Valkey `--loglevel verbose` → `notice` ✅ KEEP

Same class as the NATS `-DVV` win (worth ~0.75 core). Valkey was logging verbosely while serving
34 round trips per transaction. Changed in `docker-compose.base.infrastructure.yaml:8`
(backup at `.pre-tuning`), valkey recreated, all 44 healthy.

**This nearly got rolled back on a false negative.** First measurement showed 96 at **392.3 ms**,
apparently a regression. Three confounds: recreating Valkey **wiped the cache** so TMS was
rebuilding DataCache, 96 was the first stage, and the dataset had grown to 215 977 rows. Given the
documented bimodality, one sample at 96 proves nothing.

Re-measured with a warm cache and 84 as an anchor — `item-25-valkey-recheck`, **225 277 rows**:

| rate | mean | p50 | p95 | completion |
|---|---|---|---|---|
| 84 | 106.8 ms | 41.2 | 535.5 | 100 % |
| 96 | **120.3 ms** ✅ | 57.5 | 459.6 | 100 % |

84 at 106.8 ms vs item-23's 99.6 ms on 11 % more data — effectively unchanged. And **96 now
qualifies at 120.3 ms**.

> **Lesson worth keeping:** after recreating Valkey, the first sweep runs on a cold cache and its
> numbers are not comparable. Anchor every sweep with a rate you have measured before.

---

## Step 8 — TP is the hotspot (highest-value remaining) 📋 QUEUED

### Investigated and rejected: Valkey auto-pipelining

`NEXT.md` #4 proposed setting `enableAutoPipelining: true` on the standalone client — it is
genuinely missing (`redis.ts:25` sets it only on the **cluster** branch, confirmed in the compiled
`redis.js` inside the running TP container).

**But it would not help.** TP's fan-in path is
`multi().sadd().smembersBuffer().exec()` (`redis.js:195`), and **ioredis auto-pipelining does not
batch `MULTI` transactions.** The 34 round trips are also one-per-inbound-NATS-message, so they
land in separate event-loop ticks and could not be coalesced within a tick anyway. Saved a
pointless image rebuild.

### ❌ MEASURED AND FALSIFIED: the O(R²) fan-in is NOT the bottleneck

`NEXT.md` called this "the largest theoretical win". **It is worth ~4 % of one core.** Benchmarked
locally against the real `FRMSMessage` protobuf, replaying the exact access pattern (on the Nth rule
result the code decodes members 1..N, so Σ(1..34) = 595 decode+`toObject` per transaction):

| variant | cost per transaction | vs original |
|---|---|---|
| original, no cache (595 decodes) | **0.508 ms** | — |
| memoized, no clone (34 decodes) | 0.130 ms | 3.9× faster |
| memoized + `structuredClone` | 1.786 ms | **0.3× — slower than not caching** |

**0.508 ms/txn × 84 txn/s = 42 ms/s ≈ 4 % of one core**, against TP's measured **297 %**. Removing
the quadratic term entirely would save ~3 % of one core out of the ~850 % the host is using. It
cannot move the SLA.

Two things worth keeping from this:

- **`structuredClone` costs more than protobuf decode+`toObject`.** The memo is only a win if it
  returns the cached object directly — which changes aliasing semantics, since the original returned
  a fresh object every call and callers were free to mutate it. So the safe version is a net loss and
  the fast version is a semantic change, for ~3 % of a core. Not worth it either way.
- A patch was written, tested and **deliberately not applied**:
  `items/_lib/patch-tp-decode-cache.js`. Verified equivalent (595→34 decodes, 0 output mismatches,
  mutation isolation preserved) and idempotent, with `.orig` backup and `node --check`. Kept only so
  the measurement is reproducible.

**Where TP's 297 % actually goes.** TP handles **34 inbound NATS messages per transaction**
(one per rule result) = ~2 856 messages/sec at 84 txn/s. 297 % / 2 856 ≈ **1.04 ms of CPU per
message** — NATS receive + protobuf decode + the Valkey `MULTI` round trip + `ruleResultAggregation`
(which re-walks every typology × rule on *every* message) + outbound encode. The cost is inherent
per-message work multiplied by 34, not one hot spot. So the real lever is **fewer rules per
typology** (fewer messages per transaction), which is a business decision, or **more CPU**.

### The old plan for the O(R²) fan-in (superseded by the measurement above)

The library **already ships the fix**: `addOneGetCount` uses `multi().sadd().scard()`
(`redis.js:217`) instead of `smembersBuffer`. But TP calls `addOneGetAll`
(`build/logic.service.js:12`) and genuinely *needs* the member values —
`saveToRedisGetAll` maps them into the `ruleList` that `ruleResultAggregation` filters per
typology. So swapping to `SCARD` requires restructuring the aggregation, not a one-line change.

The profile puts TP at **297 % CPU, 3.5× the next service**, and it is the stage that blew up in
item-18 (`typology_p95` 7 → 3 476 ms). Two known code-level causes, both from `NEXT.md`:

1. **Valkey auto-pipelining is off.** `REDIS_IS_CLUSTER=false`, and `frms-coe-lib` only sets
   `enableAutoPipelining: true` on the **cluster** branch (`services/redis.ts:21-47`). TP makes
   **34 sequential Valkey round trips per transaction**. ioredis supports auto-pipelining on
   standalone clients; Tazama just never sets it. This directly attacks the serialization the
   profile points at (no service at its cap, host has idle CPU, latency still collapses).
2. **O(R²) fan-in.** `MULTI[SADD, SMEMBERS]` plus a protobuf decode of the whole growing member
   set on every rule result = Σ(1..34) = **595 decodes/txn**, quadratic in rule count.

Also cheap and in the same class as the NATS `-DVV` win (which was worth ~0.75 core): Valkey runs
`--loglevel verbose` (`docker-compose.base.infrastructure.yaml:8`) while handling 34 round trips
per transaction. Drop to `notice`.

---

## Scoreboard

| item | change | status | qualified TPS | rows |
|---|---|---|---|---|
| 18 | control, loadgen moved to `.41` | ✅ keep | **48** | 149 k |
| 19 | `NODE_ENV=production` (rule tier only) | ✅ keep | **60** | 156 k |
| — | profile `.32`/`.34` | ✅ done | n/a | — |
| 20 | `LOG_LEVEL=error` (all txn-path) | ✅ keep | **72** | 162 k |
| 21 | ceiling probe 72/84/96 | ✅ done | 84 | 170 k |
| 22 | certification ×3 at 72/84 | ✅ pass 3/3 | **84** @ 162.9 ms | 181–196 k |
| — | sweep warm-up fix | ✅ keep | measurement fix | — |
| 23 | `jit=off` | ✅ keep | 84 @ 99.6 ms | 203 k |
| 24/25 | Valkey `--loglevel notice` | ✅ keep | 96 @ 120.3 ms (single) | 216–225 k |
| 26 | certification ×3 at 96 | ❌ **fail 3/3** | 222 / 235 / 208 ms | 233–252 k |
| **27** | **final certification ×3 at 84/90** | ✅ **pass 3/3** | **84 @ 104.6 ms worst** | **261–277 k** |

### Headline: qualified TPS **48 → 84 (+75 %)**, certified 3/3, configuration only, no hardware change

Measured on a system that grew from **149 k to 277 k pacs002 rows (+86 %)** during the work — rule
cost is history-sensitive, so every later result sits on a harder system than the one before.

### Final configuration (this is the certified-84 state)

| setting | value | source |
|---|---|---|
| `NODE_ENV` | **`production` on the 33 rules**, `dev` on TMS/ED/TP/TADP/EF | item 19 — core blocked by `REDIS_AUTH` |
| `LOG_LEVEL` | **`error`** on all 6 txn-path env files | item 20 |
| Postgres `jit` | **`off`** (`ALTER SYSTEM`, no restart) | item 23 |
| Valkey command | **`--loglevel notice`** (was `verbose`) | item 24 |
| load generator | **`.41` jump host** (was `.34`, the DB host) | item 18 |
| TP `MAX_CPU` / `LOCAL_CACHE_ENABLED` | 8 / `true` | pre-existing |
| ED, TADP `MAX_CPU` | 4 | pre-existing |
| TMS `MAX_CPU` | 2 | pre-existing |
| `APM_ACTIVE` | `false` everywhere | pre-existing |
| NATS command | `["-m","8222"]` | pre-existing |
| `max_connections` / `shared_buffers` / `effective_cache_size` / `random_page_cost` | 600 / 4 GB / 24 GB / 1.1 | pre-existing |

Verified live: 44 containers up, none unhealthy, `nats=["-m","8222"]`,
`valkey=[...,"--loglevel","notice"]`.

### Rollbacks performed

| change | why rolled back |
|---|---|
| `NODE_ENV=production` on TMS/ED/TP/TADP/EF | production makes `REDIS_AUTH` required; Valkey has **no password**, so workers threw and `ef` crashlooped 13×. Reverted to `dev`; stack healthy. `LOG_LEVEL=error` achieved the same goal without auth. |
| Valkey `notice` — nearly rolled back | first measurement looked like a regression (96 @ 392 ms) but was cold-cache + first-stage + bigger dataset. Re-measured with a warm cache and an 84 anchor: fine. **Kept.** |
| 96 txn/s as a claim | failed certification 3/3. Not quoted. |
| 90 txn/s as a claim | bimodal — 2 of 3 would pass, 1 blew out to 1 080 ms. Not quoted. |

### What to do next to break the 84/90 knee

Configuration is exhausted; the remaining levers are code. In expected-value order:

1. **Named prepared statements in the 32 unnamed rules** — the only *confirmed*, unexploited
   bottleneck: planning 1.63–1.84 ms vs execution ~1.3 ms, ×~1 630 queries/s ≈ 260 % of a CPU.
2. **TP's O(R²) fan-in** — TP is the largest single consumer (297 % CPU). Needs restructuring
   `ruleResultAggregation` so `SCARD` can replace `SMEMBERS` (the library method already exists).
3. **More vCPU on `.32`** — the cheapest certain win. `.32` hits 14 % idle with run queue 53 while
   `.34` sits ~80 % idle. Do **not** add DB capacity.
4. **Reset `pg_stat_*` and re-derive seq scans** — current counters are cumulative and pre-date the
   index fixes, so they cannot be attributed to today's config.
5. **Normalize `credttm`**, then drop the 28-rule `::timestamptz` casts (blocked on the 1 000
   mixed-format rows — a correctness bug if done first).

## Rules for this push

1. `HOT_ACCOUNTS=50` on every sweep. Non-negotiable.
2. One change per item, measured, before the next.
3. Record `pacs002_rows_before` and compare only across similar volumes.
4. Near the knee the system is **bimodal** — certify anything quoted with 3 repeats, worst case.
5. Never generate load on `core`.
