# Tazama Knowledgebase — Architecture, Message Flow & Performance Characteristics

> Scope: the deployment on `10.10.80.32` (Tazama Core), `10.10.80.34` (Postgres),
> `10.10.80.41` (Elastic APM). Tazama version **3.0.0**, DockerHub full-service
> profile. Every number in this document was measured on this rig on **2026‑07‑29**,
> not copied from upstream documentation.

---

## 1. What Tazama is

Tazama is an open-source real-time financial-crime / fraud detection platform. It
receives ISO 20022 payment messages, runs a configurable battery of **rules** against
transaction history, aggregates rule scores into **typologies**, and produces an
**evaluation** verdict (alert / no-alert / interdict).

The critical architectural fact for performance work:

> **Tazama is not a request/response system. It is an ingest API bolted onto an
> asynchronous fan-out pipeline.** The HTTP call returns long before the decision
> exists.

This single property invalidates most naive load-test conclusions — see §6.

---

## 2. Deployed topology

| Host | Name | vCPU | RAM | Role |
|---|---|---|---|---|
| 10.10.80.32 | `tazama-core` | 8 (Xeon E5‑2683 v4 @2.1 GHz, VMware) | 19.5 GB | 44 containers: TMS, ED, TP, TADP, EF, admin, 33 rule processors, NATS, Valkey, Hasura, pgAdmin |
| 10.10.80.34 | `tazama-postgres` | 8 | 15.8 GB | PostgreSQL 18.4 (port `15432`) |
| 10.10.80.41 | `tazama-apm` | 6 | 7.6 GB | Elasticsearch 8.15, Kibana, apm-server, event-sidecar, lumberjack |

Network: `.34 → .32` RTT **0.43 ms**. Developer workstation → `.32` RTT **14.8 ms with
±14.6 ms jitter**. This 34× difference matters — see §7.2.

**Container resource limits: none.** All 44 containers have `NanoCpus=0` and
`Memory=0`, so they compete freely for 8 cores with no reservations and no isolation
for the singleton services on the critical path.

---

## 3. Message flow — what actually happens

### 3.1 The two message types are wildly asymmetric

The routing configuration (`configuration.network_map`) contains exactly **one** message
entry:

```json
{ "txTp": "pacs.002.001.12",
  "typologies": [ { "id": "typology-processor@1.0.0", "cfg": "000@1.0.0",
                    "rules": [ 33 numbered rules + "EFRuP@1.0.0" ] } ] }
```

Consequences, and this is the crux of measuring "pacs.008 vs pacs.002 performance":

| | pacs.008 | pacs.002 |
|---|---|---|
| Postgres writes inside TMS (before the 200) | **8 INSERTs** in 3 sequential await groups | **2 INSERTs** |
| Valkey | 1 `SET` (DataCache) | 1 `GET` (+1 PG `SELECT` on miss) |
| Writes entity / account / account_holder / transaction graph | yes | transaction row only |
| **Triggers rules** | **no** | **yes — all 34** |
| **Cost at the Event Director** | **full `network_map` SELECT, every single message** | node-cache hit after warm-up |
| Downstream NATS messages | 1 (dead-ends at ED) | **~70** |
| Relative cost | ~4× the write path | write path **+ entire fan-out** |

Two refinements that are easy to get wrong:

- pacs.008 triggers no rules **only because the shipped network map contains no
  `pacs.008.001.10` entry** — there is nothing type-specific in the code doing this.
- **pacs.008 is *more* expensive at the Event Director than pacs.002.** ED caches only
  keys derived from the map's own messages, so `DEFAULT:pacs.008.001.10` is never
  cached — there is no negative caching. Every pacs.008, forever, misses the cache and
  re-runs `SELECT configuration FROM network_map WHERE active = $1`. In mixed traffic
  that is a Postgres round trip for ~50 % of ingested messages, in a service whose
  steady state is supposed to involve zero DB access.

**pacs.008 is a data-preparation message. pacs.002 is the trigger.** Load-testing
pacs.008 alone exercises almost none of the platform. Any meaningful throughput number
must be quoted as **transaction pairs per second** (one pacs.008 followed by its
paired pacs.002 sharing an `EndToEndId`).

### 3.2 The pipeline

```
Newman/client
   │  POST /v1/evaluate/iso20022/pacs.008.001.10   ── 200 OK ──┐
   │  POST /v1/evaluate/iso20022/pacs.002.001.12   ── 200 OK ──┤ SYNCHRONOUS
   ▼                                                           │ (this is all the
 TMS ─ validate ─ write raw_history ─ write event_history ──────┘  client ever sees)
   │
   └─ NATS publish ──► Event Director (ED)
                          │ reads network_map (cached in Valkey)
                          │ Promise.all over 34 rules  ← ONE message becomes 34
                          ▼
              ┌────────── 34 rule processors (parallel) ──────────┐
              │ each queries raw_history / event_history          │
              └──────────────────┬───────────────────────────────┘
                                 ▼
                    Typology Processor (TP)  ← fan-in barrier:
                    accumulates all 34 rule results in Valkey,
                    only then computes the typology score
                                 ▼
                    TADProc  ── writes ──►  evaluation.evaluation
```

**Amplification factor: 1 pacs.002 in → 34 rule invocations → 34 result messages back.**
At 20 TPS that is ~1 360 NATS messages/sec and ~680 Valkey accumulate operations/sec.

### 3.3 The fan-in is the fragile part

TP cannot emit until it has all 34 rule results. It holds partial state in Valkey
(measured: 448 700 keyspace hits / 48 573 misses, 1.88 M commands — Valkey is on the
critical path of every rule result). If **any one** of the 34 rule results never
arrives, the typology never completes and **no evaluation row is ever written**. There
is no partial-result path: of 2 903 stored evaluations, **every single one has exactly
34 rule results — zero partials**.

So the failure mode under stress is not degradation. It is **binary, silent loss of
whole transactions.**

There are actually **two** Valkey barriers, and both are `SADD`-based sets with **no
TTL**:

| Barrier | Where | Key | Gate |
|---|---|---|---|
| Wait for all rules of a typology | TP | `${tenantId}:${transactionId}` | `ruleResults.length < typology.rules.length` |
| Wait for all typologies | TADProc | `EA_${tenantId}_${transactionID}_TP` | `typologyCount < typologies.length` |

Three consequences that matter enormously for interpreting a load test:

1. **O(R²) fan-in cost.** TP does `MULTI [SADD, SMEMBERS]` and protobuf-decodes the
   *entire growing set* on **every** rule result. For R=34 that is Σ(1..34) = **595
   rule-result decodes per transaction**. This is real CPU that is *not* counted in any
   rule's `prcgTm`, and it is why upstream benchmarks needed 400–500 TP pods against only
   ~16 rule pods (§9.1).
2. **No TTL means leaked keys are permanent.** If any rule never responds, its partial
   set survives forever. **A rising Valkey key count is therefore a direct, reliable
   signal of incomplete fan-in** — add it to monitoring.
3. **A duplicate/redelivered rule result is a distinct set member** (members are exact
   bytes and `prcgTm` differs per execution), pushing the count to N+1. TP's gate is
   `<`, so it double-publishes; TADProc then requires **strict equality**
   (`=== typologyCount`), so N+1 ≠ N and the evaluation is **silently dropped — no row,
   no alert — after the key was already deleted.** A second independent silent-loss path.

---

## 4. Configuration that governs throughput

### 4.1 `MAX_CPU=1` on every service

```
frms-coe-lib/src/config/processor.config.ts:52   const maxCPU = process.env.MAX_CPU ?? '1';
event-director/src/index.ts:61                   if (cluster.isPrimary && configuration.maxCPU !== 1) { ... }
rule-executer/src/index.ts:74                    if (cluster.isPrimary && configuration.maxCPU !== 1) { ... }
```

`MAX_CPU=1` means **no Node cluster forking** — each service is a single process on a
single thread. Measured on every one of the 17 env files on this rig.

Nuance that is easy to get wrong: raising `MAX_CPU` on the **rule tier** will *not* add
capacity, because the rule tier is already aggregate-CPU-bound across 8 cores — more
workers just add contention. It is potentially useful on the **singletons**
(TMS, ED, TP, TADP), each of which is one process handling 100 % of traffic.

### 4.2 Per-service singleton ceilings (derived from measured stage times)

| Service | Measured avg | Single-process ceiling |
|---|---|---|
| TMS (data prep, ×2 messages) | 13.1 ms each | ~38 TPS |
| Event Director | 0.48 ms | ~2 000 TPS |
| TADProc | 18.2 ms | ~55 TPS |

### 4.3 Aggregate CPU ceiling

Summed rule CPU per transaction (all 34 rules) — measured across 2 903 evaluations:

| | avg | p95 | max |
|---|---|---|---|
| Σ of 34 rule `prcgTm` | **249.0 ms** | 370.1 ms | 1 379 ms |

Add TMS (2 × 13.1), ED (0.5), TADP (18.2) ≈ **~294 ms of CPU work per transaction.**

```
8 cores ÷ 0.294 CPU-s per txn ≈ 27 TPS   ← absolute ceiling at 100 % CPU
                                ~16–20 TPS realistically (Node + NATS + 44-container
                                context switching never reach 100 % useful CPU)
```

### 4.4 NATS: core mode, not JetStream

- `STARTUP_TYPE=nats` in every env file → `natsService.ts`, i.e. **core NATS with queue
  groups**. Fire-and-forget: no persistence, no redelivery, no backpressure. Messages to
  a slow consumer are dropped.
- Server launched with **`-DVV`** (debug + double trace) — full per-message trace logging,
  a significant and pointless throughput tax under load.
- **Monitoring is not enabled.** Port `18222→8222` is published but nothing listens
  inside the container (no `-m 8222`), so `/varz`, `/connz` and slow-consumer counters
  are unavailable. This is a blind spot that must be closed before serious testing.

### 4.5 PostgreSQL — the actual bottleneck

```
max_connections   = 100      ← the binding constraint
shared_buffers    = 128 MB   ← stock default on a 15.8 GB host
work_mem          = 4 MB
effective_cache_size = 4 GB
synchronous_commit = on
```

**There is no PgBouncer** — no container running, and no definition in any compose file
on the host. Every service connects directly to `10.10.80.34:15432`.

Each rule service carries **three independent database configs**:

```
RAW_HISTORY_DATABASE_HOST     = 10.10.80.34
EVENT_HISTORY_DATABASE_HOST   = 10.10.80.34
CONFIGURATION_DATABASE_HOST   = 10.10.80.34
```

Crucially, **no pool sizing is set anywhere in Tazama's code** — every builder passes only
host/port/database/user/password to `new Pool()`. So node-postgres library defaults apply:

```
max: 10                      ← per pool, per process
idleTimeoutMillis: 10000
connectionTimeoutMillis: 0   ← UNBOUNDED acquire queue (never times out)
```

Demand is therefore `Σ(pools × 10 × workers × replicas)`:

| Service | pg pools | Connections at max |
|---|---|---|
| 33 × rule processor | 3 each | **990** |
| tms-service | 2 | 20 |
| event-adjudicator (TADP) | 2 | 20 |
| event-director | 1 | 10 |
| typology-processor | 1 | 10 |
| event-flow | 1 | 10 |
| **Total potential** | | **≈ 1 060** |

**≈ 1 060 potential connections against `max_connections = 100`** — a 10× oversubscription
with no pooler in the middle. See §6 for what actually happens.

Note the two distinct failure signatures this produces: Postgres refuses new physical
connections with `sorry, too many clients already` (server-side, what we observed),
while `connectionTimeoutMillis: 0` means an application waiting for a *pool slot* blocks
**indefinitely rather than erroring** — which is why the typology stage shows seconds
rather than exceptions (§5.2).

### 4.6 Caching

`LOCAL_CACHE_ENABLED=false` and `DISTRIBUTED_CACHE_ENABLED=false` on ED/TP/TADP
(`*_CACHETTL=300`). Valkey is still heavily used — that traffic is the rule-result
fan-in accumulator, which is separate from these feature flags.

---

## 5. Observability — Tazama times itself

**The single most valuable discovery for performance work on this platform:** every
evaluation document already contains a complete nanosecond-precision latency breakdown.
No instrumentation required.

`evaluation.evaluation` is a `jsonb` column (with generated `messageid`/`tenantid`):

```jsonc
{ "report": {
    "status": "NALT",
    "metaData":   { "prcgTmDP": 9998300,      // data prep  (ns)
                    "prcgTmED": 470407,       // event director (ns)
                    "traceParent": "00-…" },  // W3C trace id → links to APM
    "tadpResult": {
      "prcgTm": 14125735,                     // TADP (ns)
      "typologyResult": [ {
          "prcgTm": 45320444,                 // typology fan-in wait (ns)
          "result": 1500,
          "workflow": { "alertThreshold": 2200, "interdictionThreshold": 2600 },
          "ruleResults": [ { "id":"002@1.0.0", "prcgTm":4427311, "wght":0,
                             "subRuleRef":".01", "indpdntVarbl":0 }, … 34 total ]
      } ] } } }
```

- All times are **nanoseconds** — divide by `1e6` for ms.
- JSON key is `prcgTmDP` (capital `DP`) although `frms-coe-lib`'s TypeScript interface
  spells the field `prcgTmDp`.
- `traceParent` is a W3C trace ID, so any row can be joined to its Elastic APM trace.
- `messageid` being a generated column means results can be attributed **by exact
  message identity** rather than by time window — essential when the async pipeline
  drains across stage boundaries.

### 5.1 Measured baseline (unloaded, single transaction)

| Stage | Time |
|---|---|
| Data prep (TMS) | 10.3 ms |
| Event Director | 0.5 ms |
| Typology fan-in | 36.0 ms |
| TADProc | 9.0 ms |
| **Internal total** | **≈ 56 ms** |

Comfortably inside a 200 ms budget — when unloaded.

### 5.2 Historical distribution (2 903 evaluations)

| Stage | p50 | avg | p95 | p99 | max |
|---|---|---|---|---|---|
| Data prep (TMS) | 10.3 | 13.1 | 29.1 | 48.4 | 231.7 |
| Event Director | 0.41 | 0.48 | 0.71 | 1.8 | 12.6 |
| **Typology processing** | **69.0** | **407.9** | **2 644.4** | **4 146.3** | **4 289.4** ⚠ |
| TADProc | 8.7 | 18.2 | 59.5 | 184.3 | 304.9 |

Read the typology row carefully: p50 of 69 ms but p95 of **2.6 seconds**. Data prep
stays flat (~13 ms) throughout. **The synchronous path is stable while the asynchronous
path collapses** — the defining signature of this system.

> ⚠ **`uint32` nanosecond wrap at 4 294.967 ms.** Every `prcgTm` field is declared
> `uint32` in `frms-coe-lib/src/helpers/proto/Full.proto` and carries **nanoseconds**, so
> any stage exceeding **4.295 s wraps modulo 2³²** — a genuine 5 s stage reports ~705 ms.
> The typology p99 (4 146 ms) and max (4 289 ms) above sit *directly on that boundary*,
> so **those two values are almost certainly truncated and the true tail is worse.**
> Any percentile computation must flag rows where Σ`prcgTm` ≪ external wall-clock delta.
> A `prcgTm` of exactly `4294967295` next to `subRuleRef: '.err'` is the `-1` "never
> measured" sentinel, not a timing.

#### What "typology processing" actually measures — and why it reaches seconds

This is easy to misread. TP's `prcgTm` covers **only the typology-config fetch, the
expression evaluation and the threshold logic**. It **excludes** the NATS wait and the
Valkey round trip, so it is *not* a fan-in wait despite behaving like one.

So why does a config fetch plus some arithmetic take 2.6 seconds at p95? Because
`LOCAL_CACHE_ENABLED=false` on TP means **every transaction issues a live, uncached
`SELECT` for its typology config** — and node-postgres is configured with
`connectionTimeoutMillis: 0`, an *unbounded* acquire queue. Once Postgres connections are
exhausted (§6), that SELECT simply blocks for as long as it takes.

**The multi-second typology times are Postgres connection starvation, not rule fan-in.**
Same root cause as the loss. Everything on this rig converges on §4.5.

Independently, upstream defect
[`typology-processor#372`](https://github.com/tazama-lf/typology-processor/issues/372)
("Typology Processor processing time is incorrect") is open against this exact field —
treat TP timings as directional.

### 5.3 Rule cost ranking (avg ms, 2 903 samples)

| Rank | Rule | avg | p95 | max | What it does |
|---|---|---|---|---|---|
| 1 | `007` | **19.07** | 33.18 | 146.50 | Outgoing transfer similarity – descriptions |
| 2 | `075` | **14.66** | 24.77 | 105.85 | Distance from habitual locations – debtor |
| 3 | `074` | **13.45** | 22.38 | 236.53 | Distance over time from last txn location |
| 4 | `001` | 8.43 | 19.25 | 85.32 | Derived account age – creditor |
| 5 | `003` | 8.03 | 17.96 | 81.86 | Account dormancy – creditor |
| … | (25 rules cluster at 6–8 ms) | | | | |
| 33 | `EFRuP` | 3.81 | 11.12 | 35.07 | Event-flow rule processor |
| 34 | `091` | 0.76 | 1.12 | 8.64 | Amount vs regulatory threshold |

The top 3 rules are the history-scanning / geospatial ones and consume **19 %** of total
rule CPU. They are the first place to look for optimisation, and the rules most
sensitive to database growth.

### 5.4 Also available

- **Elastic APM** on `.41` — auto-instrumented traces from all app containers
  (`APM_ACTIVE=true`, `APM_URL=http://10.10.80.41:8200`). ~39 k traces already captured.
  Best for *where inside a service* time goes.
- **event-sidecar / lumberjack** log pipeline — wired and reachable, but only carries
  data when application code makes explicit `loggerService.log()` calls. It is **not**
  auto-instrumented like APM, so do not expect request-level logs from it.

---

## 6. ⚠ The measurement trap (and the proven inflection point)

A concurrency ramp was run on 2026‑07‑29 (Newman, 1→12 workers, 375 transaction pairs).

**HTTP layer — looks perfectly healthy:**

| Workers | Achieved TPS | ingest p50 | ingest p95 | non-200 |
|---|---|---|---|---|
| 1 | 4.5 | 49 ms | 313 ms | 0 |
| 4 | 13.5 | 86 ms | 272 ms | 0 |
| 8 | 24.7 | 93 ms | 230 ms | 0 |
| 12 | 27.0 | 146 ms | 287 ms | 3 |

**Database layer — the truth:**

| | submitted | evaluated | loss |
|---|---|---|---|
| All stages | **375** | **69** | **~82 %** |
| W=1 | 15 | 15 | 0 % |
| W=4 | 60 | **0** | **100 %** |
| W=8 | 120 | **0** | **100 %** |
| W=12 | 180 | 50 | 72 % |

All 375 pacs.002 messages persisted to `raw_history` — ingestion was flawless. Yet four
out of five transactions **never produced a decision**, and the client received `200 OK`
every time.

### Root cause — confirmed from logs, not inferred

```
tazama-tadp-1 :  298 ×  error: sorry, too many clients already
tazama-tp-1   :  159 ×  error: sorry, too many clients already
tazama-ed-1   :    4 ×  error: sorry, too many clients already
```

PostgreSQL `max_connections=100`, no PgBouncer, ≈1 060 potential pooled connections
(§4.5). Under concurrency the pools demand more than 100 and Postgres starts refusing.

### The exact failure mechanism — proven from Valkey state

Inspecting the leaked Valkey keys after the ramp settles the question completely. Valkey
went from **85 → 244 keys**, and every one of the leaked keys looks like this:

```
DEFAULT:b294e213074246af9256489026556083   type=set   ttl=-1   card=34
DEFAULT:f01bf662797242aeaa5cd485d4940464   type=set   ttl=-1   card=34
```

`card=34` — **all 34 rule results arrived.** The rule tier did its job. The fan-in
completed. And still no evaluation was written, and the key was never cleaned up.

So the chain is:

1. All 34 rules execute successfully and `SADD` their results into Valkey.
2. TP sees 34 of 34, passes its gate, and proceeds — then calls `getTypologyConfig()`,
   which is an **uncached `SELECT`** because `LOCAL_CACHE_ENABLED=false` on TP.
3. Postgres refuses the connection → `sorry, too many clients already` (**159 occurrences
   in `tazama-tp-1`**, 298 in `tazama-tadp-1`).
4. TP throws. It never publishes to TADProc, and never reaches its `deleteKey`.
5. **No evaluation row. No alert. A permanently leaked 34-member set.**

> The loss is **not** rule-tier failure and **not** NATS drops. It is the Typology
> Processor dying on a single uncached config query, *after* all the expensive work was
> already done. Every transaction lost had already burned its full ~249 ms of rule CPU.

This makes two remediations far more valuable than they first appear: fixing connection
capacity (#1) **and** enabling TP's local cache (#7), which removes the exact query that
fails. It also yields a precise diagnostic:

| Valkey key state | Meaning |
|---|---|
| `SCARD = 34`, `TTL = -1` | All rules done; **TP failed to publish** (this rig's failure) |
| `SCARD < 34`, `TTL = -1` | Rule-tier loss or NATS drop — rules never all arrived |
| `EA_*` keys accumulating | TADProc-side fan-in failure |

> **The point of inflection on this infrastructure is PostgreSQL connection
> exhaustion — and it manifests as silent data loss, not as slow responses.**
> It bites somewhere between 4.5 and 13.5 TPS, far below the ~27 TPS CPU ceiling.

The 3.2 % loss visible in the pre-existing historical data (2 999 submitted → 2 903
evaluated) was the same defect showing up under gentler load.

---

## 7. Load generation with Newman

### 7.1 What the stock collection does, and why it can't be used as-is

`Newman/Newman - 3.1. (NO-AUTH) Public DockerHub Full-Service Test` runs 4 requests per
iteration:

1. `GET {{tazamaTMSUrl}}` — health check **and** builds both messages via a 2 982-line
   pre-request script
2. `POST` pacs.008
3. `POST` pacs.002
4. `GET /v1/admin/reports/getreportbymsgid?msgid=…` — fetch the evaluation

Three blocking problems for load testing:

1. **Request 4 is a race.** Verified: it returned `204 No Content` 302 ms after the
   pacs.002, then the same msgId returned `200 OK` when queried later, and the
   evaluation was in the database with `status: NALT`. The stock collection reports a
   `JSONError` failure for a transaction that succeeded perfectly. Under load this
   produces meaningless red.
2. **Message generation runs per iteration**, on the generator, inside the timed loop —
   load-generator CPU cost contaminating the measurement.
3. **Newman is closed-loop and single-process.** No concurrency, no arrival-rate control.

### 7.2 Generator placement

Measured to the same target:

| From | RTT | TMS response |
|---|---|---|
| Developer workstation | 14.77 ms (±14.6 jitter) | 43.7 ms |
| `10.10.80.34` | **0.43 ms** | **4.4 ms** |

At a 200 ms SLA, ~15 ms of jittery RTT is ~7 % of the budget spent on the network, and
the jitter alone (±14.6 ms) exceeds the entire Event Director stage. **Run the generator
on `.34`** (node v22.15.1 and jq are present; `bc` is not — install it). `.34` is the DB
host but sits at load 0.04 and, critically, does not contend with the app tier on `.32`,
which is the thing under measurement. Never generate load on `.32`.

### 7.3 The harness in this repo

`loadgen/` solves all three problems:

| File | Purpose |
|---|---|
| `generate-payloads.js` | Runs Tazama's **own** utils library once, up-front, to emit N payload pairs (400 pairs in 0.1 s). Byte-identical to what the official collection produces. `--hot-accounts N` reuses an account pool so history-scanning rules take their realistic path. |
| `tazama-load.postman_collection.json` | Minimal 2-POST collection, bodies injected from `--iteration-data`. **Zero** pre-request scripts. |
| `run-ramp.sh` | Runs concurrency stages, launches W parallel Newman processes over **disjoint** payload slices, records achieved TPS + ingest percentiles, and writes an exact msgId manifest per stage. |
| `analyze.sh` | Joins each stage's msgId manifest against the evaluation DB → end-to-end stage latencies **and completion ratio**. |

Disjoint slices matter: duplicate MsgIds collide with the
`unique_msgid_evaluation UNIQUE (messageid, tenantid)` constraint and would be silently
dropped, faking loss.

### 7.3.1 Mandatory warm-up (upstream bug)

Event Director has a **variable-shadowing bug** on its cache-miss path:

```ts
let networkMap: NetworkMap | undefined;                 // outer binding
...
} else {                                                // cache MISS
  for (const networkMap of networkConfigurationList) {  // ← SHADOWS the outer binding
    prunedMessage = networkMap.messages.filter(...);    //   outer stays undefined
  }
}
if (prunedMessage.length && networkMap) {               // ← false: no rules dispatched
```

The outer binding is only ever assigned on the cache-**hit** path. Effect: after every
cold start, and after every `NETWORK_MAP_ACTIVATED` cache eviction, **exactly one
transaction per `(tenant, txTp)` produces zero rule dispatches** and therefore never
produces an evaluation.

> **Always send one discarded warm-up transaction per `(tenant, txTp)` before a measured
> run**, or your first transaction will be counted as loss. This also matters when
> interpreting the ramp in §6 — one of the missing evaluations is this bug, not capacity.

### 7.4 Newman's remaining limitation

Newman is closed-loop: each worker waits for a response before sending again. So the
harness ramps **concurrency** and reports the TPS that resulted. That is sufficient to
locate a knee, but it cannot hold a fixed arrival rate, and closed-loop generators
mask overload (they slow down instead of queueing). For rate-controlled open-loop
verification once the DB fix is in, drive the same pre-generated payloads with `k6` or
`vegeta`. Keep Newman as the functional-correctness and payload-fidelity tool — it owns
the authoritative message shapes.

---

## 8. Remediation backlog, ranked by evidence

| # | Change | Why | Confidence |
|---|---|---|---|
| 1 | **Add PgBouncer** (transaction pooling) in front of `.34`, or raise `max_connections` to ≥ 400 and cap per-service pool size | Proven cause of ~82 % loss | **Measured** |
| 2 | Drop NATS `-DVV`; add `-m 8222` | Per-message trace logging under load; monitoring blind spot | High |
| 3 | `shared_buffers` 128 MB → ~4 GB | Stock default on a 15.8 GB host | High |
| 4 | `NODE_ENV=dev` → `production` (17 env files) | Dev-mode overhead across 44 containers | Medium |
| 5 | Raise `MAX_CPU` on **singletons only** (TMS/ED/TP/TADP) | Each is 1 process for 100 % of traffic; do *not* do this to the rule tier | Medium |
| 6 | CPU reservations for singletons | 44 unlimited containers on 8 cores starve the critical path | Medium |
| 7 | **`LOCAL_CACHE_ENABLED=true` on typology-processor** (min.), also ED/TADP | Removes an uncached typology-config `SELECT` per transaction — the thing that blocks for seconds under pool starvation (§5.2) | **High** |
| 8 | **`APM_ACTIVE=false` for throughput runs** | Upstream measures APM at 20–30 % overhead; ELK on→off worth 1.7–2.3× (§9.1) | **High** |
| 9 | Valkey: set `maxmemory` + `maxmemory-policy`; drop `--loglevel verbose` | Fan-in sets have **no TTL** and leak permanently on incomplete fan-in (§3.3) | Medium |
| 10 | `net.ipv4.tcp_max_syn_backlog` 256 → 4096 | Accept-queue depth at high connection rates | Low |
| 11 | Optimise / index for rules `007`, `075`, `074` | 19 % of rule CPU; most sensitive to data growth | Medium |

Re-test after **each** change — fixing #1 will move the bottleneck, and the next
ceiling is expected to be aggregate CPU at roughly 16–27 TPS.

**Do not** add replicas of rule processors with distinct `FUNCTION_NAME` values as a
scaling attempt — that duplicates work rather than sharding it (§9.2).

---

## 9. Upstream context — what Tazama has published

Source: analysis of `tazama-lf` at HEAD plus the `docs` repo. **Version caveat:** upstream
HEAD is services `4.0.0` / `frms-coe-lib 8.2.0`, whereas this rig runs
`TAZAMA_VERSION=3.0.0` and its network map uses `@1.0.0` rule identifiers. Findings in
this section are **code-derived from HEAD** and should be re-verified against 3.0.0
before being treated as facts about this deployment. Everything in §1–§8 was measured
directly on this rig.

### 9.1 Published benchmarks — all ArangoDB-era, none for PostgreSQL

| Metric | Value | Context |
|---|---|---|
| Best measured throughput | **2 496.83 FTPS** (3 525 msg/s) | ArangoDB 4-SplitDB, Azure AKS, **June 2024** |
| Design target | **3 000 FTPS @ 35 ms** | `docs/Knowledge-Articles/Performance-A-Journey.md` |
| Current-era SLA (BIAR dashboard) | **5 s** | 140× looser than the 35 ms design target; nobody reconciles them |
| Published p95/p99 SLO | **none exists** | |

**There is no PostgreSQL-era performance figure anywhere in the project.** The
`postgres-poc` repo contains only a README. `Performance-Testing-Strategy-Document.md` is
a 25-line skeleton of headings. Issue *"Performance benchmark baseline post-NATS"* has a
body that reads literally *"What is the number?"* and was closed with no number recorded.

> **This exercise is establishing the first Postgres-era Tazama baseline that exists.**

Pod allocations that produced the 2 496 FTPS figure — the most useful sizing artifact:

| Config | TMS | ED | **TP** | **TADP** | Rules | Redis | NATS |
|---|---|---|---|---|---|---|---|
| 4-SplitDB | 100 | 150 | **400** | **400** | 16 | 60 | 12 |

**TP and TADProc dominate the pod budget by 3–5× over the rule tier** — independent
confirmation of the O(R²) fan-in in §3.3. That run used ~30 nodes of 32 vCPU
(~$589/day). Note upstream also reduced typologies *from 26 to 6* specifically to make TP
and TADProc keep up.

Cost-tiered sizing ladder (`Infrastructure-Spec-For-Tazama.md`), for calibration against
our single 8-core VM:

| Tier | ELK | FTPS | TP pods | TADP pods |
|---|---|---|---|---|
| $1 k/mo | on | **45** | 70 | 35 |
| $5 k/mo | on | 242 | 240 | 105 |
| $5 k/mo | **off** | **408** | 280 | 100 |
| $10 k/mo | **off** | 1 116 | 600 | 300 |

Two things to take from this: **ELK/APM on→off is worth 1.7–2.3×** throughput (corroborated
elsewhere as *"APM = 20–30 % overhead"*), and even the $1 k/mo tier needed **70 TP pods** to
reach 45 FTPS. Our ~15–25 TPS on one 8-core VM with a single TP process is entirely
consistent with that scaling curve.

> **`APM_ACTIVE=true` is currently set on this rig**, against an upstream default of
> `false`. We are paying that 20–30 % tax. Turn it off for throughput runs and back on
> for a separate low-rate trace-waterfall run.

### 9.2 Scale-out primitive

Horizontal scaling is **NATS queue groups**, and the queue-group name **is
`FUNCTION_NAME`** (dots→underscores). Therefore:

> **Replicas must share the same `FUNCTION_NAME` to shard work. Two replicas with
> *different* `FUNCTION_NAME` each receive every message — that is duplicated work, not
> scaling.**

There is **no HPA/KEDA** for any Tazama processor in any Helm chart; autoscaling exists
only as four open TSC issues from 2023. `MAX_CPU` in-pod forking is the other lever
(benchmarks used `2`).

### 9.3 Transport has no safety net

`STARTUP_TYPE` is **dead** — JetStream was removed; `iStartupConfig.ts` comments
*"Always 'nats'; the JetStream transport has been removed."* `ACK_POLICY`,
`PRODUCER_STORAGE`, `PRODUCER_RETENTION_POLICY` are all dead env vars still present in
our env files. Upstream docs state plainly: *"there are no delivery guarantees, no retry
mechanisms and no acknowledgements."*

Worse, the consume loop **deliberately does not await the handler** (comment:
*"keep onMessage fire-and-forget (preserving transaction-plane throughput)"*). There is no
prefetch, ack-wait, in-flight cap or backpressure anywhere. A saturated consumer
accumulates unbounded promises → RSS growth → NATS server `max_pending` (64 MB default)
→ **the server disconnects it as a slow consumer, losing everything queued.** This is the
second failure mode to instrument for, after Postgres connections.

### 9.4 The event-sidecar / lumberjack question, settled

At HEAD, `frms-coe-lib/src/services/logger.ts` declares
`lumberjackService: LumberjackGRPCService | undefined = undefined` and **never assigns
it**. `SIDECAR_HOST` is parsed into config and **never consumed**. There are zero call
sites of `new LumberjackGRPCService(...)`.

> **It is dead code.** No log can reach event-sidecar or lumberjack regardless of
> configuration, which is why those containers sit idle. This supersedes the earlier
> working theory that logs merely required explicit `loggerService` calls. (Verify against
> 3.0.0 before acting, per the version caveat above.)

Also note: `LOG_LEVEL='info'` is written **with literal quotes** in our env files. The
parser lowercases but does not strip quotes, so the value may fall through its `switch`
to `default: break`, leaving all log methods as no-ops. Cheap to verify, and it means
logging overhead may already be nil.

### 9.5 Instrumentation gaps to plan around

- **No ingress timestamp exists anywhere in the payload.** Total pipeline latency is *not*
  derivable from the evaluation document — it must be measured externally. This is exactly
  why our harness keeps a msgId manifest with external wall-clock stamps.
- **No Prometheus, no `/metrics`, no OpenTelemetry.** The only `/health` endpoint is
  tms-service's, and it returns a static `{status:'UP'}` without consulting the DB. No
  liveness/readiness probes exist anywhere.
- The residual between Σ`prcgTm` and external wall clock **is the queueing latency**, and
  it is unmeasured by design. Hunting that residual is the point of the exercise.

---

## 10. Caveats on every number here

- **Data volume is small**: 3 000 pacs.008 / 3 000 pacs.002, only **346 accounts**. The
  stock generator creates a brand-new random debtor and creditor per transaction, so
  history-scanning rules find almost nothing and take their cheapest path. Real-world
  rule cost will be **higher**, and will grow as history accumulates. Use
  `--hot-accounts` to model this.
- The ramp in §6 was generated from the workstation over a jittery 14.8 ms link. Ingest
  percentiles there include network noise; the DB-side numbers do not.
- The ~27 TPS CPU ceiling is **calculated**, not observed. The observed ~27 TPS plateau
  is consistent with it but confounded by the closed-loop generator. Only the DB
  connection exhaustion is directly proven.
- `docker stats` on `.32` reports a 7.485 GiB memory ceiling while `free` and
  `docker info` both report 19.49 GiB. This is a stale-daemon artifact (the VM almost
  certainly had memory hot-added after `dockerd` started, 40 days ago). Trust
  19.49 GiB; use host-level metrics, not `docker stats`, for memory.
- 33 rule processors are running, not 39. `034`, `035`, `036`, `037`, `901`, `902` are
  configured in the Postman environment but absent from this deployment; the network map
  routes to the 33 present plus `EFRuP`.
- **Timing tails above 4.295 s are unreliable** by construction (§5.2). Treat the typology
  p99/max as lower bounds.
- Exactly one of the "lost" transactions per `(tenant, txTp)` in §6 is the Event Director
  warm-up bug (§7.3.1), not capacity. At 375 transactions this is noise, but it matters
  when testing small batches.
- §9 is derived from **upstream HEAD (4.0.0 / lib 8.2.0)**; this rig runs **3.0.0**. Treat
  §9 as strong hypotheses to verify, and §1–§8 as measured fact.
