# Tazama Performance Test Plan — pacs.008 / pacs.002

Companion to [`tazama-knowledgebase.md`](./tazama-knowledgebase.md), which holds the
architecture and the measured baseline. This document is the **method**: what to measure,
how, in what order, and how to know when you've found the answer.

Target: `10.10.80.32` (Tazama Core, 8 vCPU / 19.5 GB) · `10.10.80.34` (Postgres 18.4) ·
`10.10.80.41` (Elastic APM). Tazama 3.0.0, 33 rule processors + `EFRuP` under one typology.

---

## 1. The question, stated precisely

> *"What TPS does it work at, with all requests under 200 ms?"*

This question has **three different answers** on Tazama, and conflating them is the single
biggest risk to this exercise. Tazama's HTTP API returns long before a decision exists,
so the number you get depends entirely on where you put the stopwatch.

| # | Lens | Definition | Measured by | Reality on this rig |
|---|---|---|---|---|
| **L1** | **Ingest latency** | `POST` → HTTP 200 from TMS | Newman / curl directly | Stays green far past the point of collapse |
| **L2** | **End-to-end evaluation latency** | pacs.002 accepted → `evaluation` row exists | Tazama's own `prcgTm` stamps + external clock | The real business SLA |
| **L3** | **Completion ratio** | evaluations produced ÷ pacs.002 submitted | SQL reconciliation by msgId | **Breaks first, and silently** |

**The trap, demonstrated.** In the calibration ramp, at 12 workers:

```
HTTP layer :  27 tps,  ingest p95 = 287 ms,  0 connection errors,  200 OK on everything
DB   layer :  180 submitted  ->  50 evaluated   ( 72 % of transactions VANISHED )
```

Across all stages: **375 submitted, 69 evaluated (~82 % loss)** — with every single
pacs.002 durably persisted in `raw_history` and every HTTP response a `200`.

> **A TPS figure derived from Newman response times alone is not merely imprecise on this
> platform — it is wrong. L3 is the primary metric. L1 is a decoy.**

### 1.1 Answering the SLA question properly

State it as: *"Tazama sustains **N TPS** with **L2 p95 < 200 ms** and **L3 ≥ 99.9 %**."*

Provisional answers from the baseline (§5 of the knowledgebase) and the calibration ramp:

| Lens | Ceiling today | Confidence |
|---|---|---|
| L1 ingest p95 < 200 ms | ~30 TPS+ | Meaningless in isolation — do not quote |
| **L2 p95 < 200 ms** | **~10–14 TPS** (unloaded internal total is ~56 ms; tail grows fast) | Medium — needs the ramp to confirm |
| **L3 ≥ 99.9 %** | **between 4.5 and 13.5 TPS** | **Measured** — 100 % at 4.5 TPS, catastrophic by 13.5 |
| Post-fix expectation | ~16–27 TPS (aggregate-CPU bound) | Calculated, unverified |

**The binding constraint today is L3, and it is a configuration defect, not a capacity
limit.** See §6.

---

## 2. Why pacs.008 and pacs.002 must be measured together

The network map routes **only `pacs.002.001.12`**. Therefore:

- **pacs.008** = data preparation. 8 Postgres INSERTs in 3 sequential await groups, plus a
  Valkey `SET`. Triggers **zero** rules. But it is *more* expensive at the Event Director
  than pacs.002, because ED never negative-caches an unrouted `txTp` and so re-runs a full
  `network_map` SELECT for **every** pacs.008.
- **pacs.002** = the trigger. 2 INSERTs, then fans out to all 34 rules → ~70 NATS messages
  and ~595 protobuf decodes in the typology fan-in.

Consequences for the plan:

1. **Quote throughput as transaction *pairs* per second** (one pacs.008 + its paired
   pacs.002 sharing an `EndToEndId`). A "messages/sec" number is ambiguous and double-counts.
2. Run **three workloads** to separate the costs:
   - **W-A: pairs** (realistic; the headline number)
   - **W-B: pacs.008 only** (isolates the write path *and* the ED negative-caching defect)
   - **W-C: pacs.002 only, against pre-seeded pacs.008 history** (isolates the fan-out)
3. `activePain001=false` on this rig, so a "financial transaction" is 2 ISO messages here,
   not the 4 assumed by upstream's FTPS figures. **Our 1 pair ≈ 1 FTPS, 2 messages.** Do not
   compare our TPS to upstream FTPS without stating this.

---

## 3. Pre-flight — do this before any number counts

Numbers gathered before these are done are not worth recording.

| # | Action | Why | Where |
|---|---|---|---|
| 1 | **Enable NATS monitoring**: add `-m 8222` to the NATS command | Right now nothing listens on 8222 inside the container, so `/varz`, `/connz` and **slow-consumer counters are invisible**. This is the #2 failure mode and we currently cannot see it. | `.32` |
| 2 | **Remove NATS `-DVV`** | Debug + double-trace logging of every message. Pure overhead. | `.32` |
| 3 | **`APM_ACTIVE=false`** for throughput runs | Upstream measures APM at 20–30 % overhead; ELK on→off is worth 1.7–2.3×. Currently **on**. Keep a separate low-rate run with it on for trace waterfalls. | `.32` env files |
| 4 | Confirm baseline is quiet | `load1 < 0.6`, `pg_stat_activity ≈ 13`, Valkey key count stable | both |
| 5 | **Purge leaked Valkey fan-in keys** (`DEFAULT:*` sets with `TTL=-1`) | 244 stale 34-member sets are currently sitting there from prior loss; they distort the leak signal | `.32` |
| 6 | Record starting counts | `select count(*) from evaluation` and `from pacs002` — reconciliation depends on these | `.34` |
| 7 | Generate payloads with unique msgIds | Duplicates hit `unique_msgid_evaluation` and are silently dropped, faking loss | loadgen |

Optional but strongly recommended before the *second* pass: `NODE_ENV=production`,
`shared_buffers` → 4 GB, `LOCAL_CACHE_ENABLED=true` on TP.

---

## 4. Instrumentation — four independent sources

Never rely on one layer. The whole point is that layers disagree.

**1. Load generator (L1).** Newman JSON reporter → per-request response times, status
codes, achieved TPS. Run it **on `.34`**, not the workstation: RTT 0.43 ms vs 14.8 ms with
±14.6 ms jitter. That jitter alone exceeds the entire Event Director stage.

**2. The `evaluation` table (L2 + L3) — the primary source.** Tazama stamps its own
nanosecond per-stage timings into every result document. No instrumentation needed:

| Path | Stage |
|---|---|
| `report.metaData.prcgTmDP` | Data prep (TMS) |
| `report.metaData.prcgTmED` | Event Director |
| `report.tadpResult.typologyResult[0].prcgTm` | Typology processing |
| `report.tadpResult.prcgTm` | TADProc |
| `…typologyResult[0].ruleResults[].prcgTm` | Each of the 34 rules |

⚠ **All values are nanoseconds in a proto `uint32` → they wrap at 4 294.967 ms.** Flag any
row where Σ`prcgTm` ≪ external wall-clock delta; `4294967295` is the "never measured"
sentinel. Read `prcgTmDP` (uppercase); `prcgTmDp` is always `0`.

**3. Host / infrastructure counters** — `collect-metrics.sh` samples these every 5 s:

| Signal | Watch for | Meaning |
|---|---|---|
| `pg_stat_activity` count vs `max_connections` | approaching 100 | **failure mode 1** |
| **Valkey key count** | monotonic climb | leaked fan-in sets = lost transactions |
| NATS `/varz` `slow_consumers` | any non-zero | **failure mode 2** |
| Host `load1`, CPU idle on `.32` | idle → 0 | aggregate CPU ceiling reached |
| Per-container CPU: TMS, ED, TP, TADP | one pinned at ~100 % | that singleton is the bottleneck |

**4. Elastic APM on `.41`** — for *where inside a service* time goes, at low rate only.
High-cardinality span names (they interpolate transaction IDs) will hurt under load.

### 4.1 The residual — where the real answer hides

There is **no ingress timestamp anywhere in the payload**, so total pipeline latency is not
derivable from the evaluation document. Compute:

```
residual  =  (external wall-clock: submit → evaluation row exists)  −  Σ(all prcgTm)
```

That residual is **queueing and fan-in wait**, which Tazama does not measure at all. It is
the quantity that explodes at the inflection point.

---

## 5. Test execution

### 5.1 Phase 0 — single-transaction baseline (n = 30, serial, 2 s apart)

Establishes the floor with zero contention. Already measured:

| Stage | Unloaded |
|---|---|
| Data prep (TMS) | 10.3 ms |
| Event Director | 0.5 ms |
| Typology | 36.0 ms |
| TADProc | 9.0 ms |
| **Internal total** | **≈ 56 ms** |

Exit criterion: **L3 = 100 %**. If a single transaction at 0.5 TPS is lost, stop and fix
that before ramping.

### 5.2 Phase 1 — concurrency ramp (the inflection hunt)

```bash
cd loadgen && npm install
node generate-payloads.js 6000 payloads.json

# terminal 2 — start BEFORE the ramp
SSHPASS='…' ./collect-metrics.sh metrics.csv

# terminal 1
ENVFILE=env-stress.json PAYLOADS=payloads.json \
  STAGES="1 2 4 6 8 12 16 24 32" ITER_PER_WORKER=60 COOLDOWN=45 \
  ./run-ramp.sh

SSHPASS='…' ./analyze.sh runs/<stamp>
```

- `COOLDOWN=45` lets the async pipeline fully drain, so a stage's stragglers aren't
  attributed to the next stage. The harness attributes by **exact msgId**, not time window,
  so overlap is handled — but a clean drain keeps the metrics CSV readable.
- The harness fires **one discarded warm-up transaction** first, working around the Event
  Director cache-miss bug that eats the first transaction per `(tenant, txTp)`.
- Disjoint payload slices per worker prevent msgId collisions.

**Stop the ramp when any holds for two consecutive stages:** L3 < 99 %, L2 p95 > 1 s, CPU
idle on `.32` < 5 %, or NATS `slow_consumers` > 0.

### 5.3 Phase 2 — steady-state soak

Take **80 % of the knee TPS** from Phase 1 and hold it for **30 minutes**. This catches what
a ramp cannot:

- Valkey key growth (leaked fan-in sets accumulating slowly)
- Postgres connection creep and bloat
- Memory growth in the unbounded-in-flight consume loop
- Latency drift as `raw_history` / `event_history` grow — **rules `007`, `075`, `074` scan
  history and will slow as data accumulates**

### 5.4 Phase 3 — workload decomposition

Repeat the knee-region stages with **W-B** (pacs.008 only) and **W-C** (pacs.002 only) to
attribute cost between the write path and the fan-out.

### 5.5 Phase 4 — realistic-history run ⚠

Everything above uses the stock generator, which creates a **brand-new random debtor and
creditor per transaction**. With only 346 accounts and 3 000 transactions of history,
history-scanning rules find nothing and take their **cheapest** path.

```bash
node generate-payloads.js 6000 payloads-hot.json --hot-accounts 50
```

This reuses a 50-account pool so rules actually scan history. **Expect materially higher
rule cost and a lower knee.** This is the number closest to production truth, and the
all-random result should be treated as an optimistic bound.

---

## 6. Expected findings and the fix–retest loop

The calibration ramp already located the bottleneck, and Valkey state proves the mechanism:

```
34 rules complete → all 34 results land in Valkey (card=34, ttl=-1)
                  → TP passes its gate
                  → TP calls getTypologyConfig()   ← UNCACHED SELECT
                  → Postgres: "sorry, too many clients already"   (159× in tp, 298× in tadp)
                  → TP throws: never publishes, never deletes the key
                  → NO evaluation row.  Full ~249 ms of rule CPU already burned.
```

Root cause: `max_connections = 100` against ≈1 060 potential pooled connections
(33 rules × 3 pools × `max:10`, plus the rest), with **no PgBouncer anywhere**.

Work the loop **one change at a time**, re-running Phase 1 after each:

| Order | Change | Expected effect |
|---|---|---|
| 1 | **PgBouncer** (transaction pooling) in front of `.34`, or `max_connections` ≥ 400 | L3 → ~100 %; the knee should move sharply right |
| 2 | **`LOCAL_CACHE_ENABLED=true` on TP** | Removes the exact query that fails; cuts one uncached SELECT per transaction |
| 3 | NATS: drop `-DVV`, add `-m 8222` | Throughput + visibility |
| 4 | `shared_buffers` 128 MB → 4 GB | DB-side headroom |
| 5 | `NODE_ENV=production` | Async pino instead of sync console, ×44 containers |
| 6 | `MAX_CPU` > 1 on **singletons only** (TMS/ED/TP/TADP) | Each handles 100 % of traffic in one thread. **Do not** do this to the rule tier — it is aggregate-CPU-bound and more workers only add contention |
| 7 | CPU reservations for singletons | 44 unlimited containers on 8 cores starve the critical path |

After #1–#2 the expected next ceiling is **aggregate CPU**: 249 ms summed rule CPU +
~45 ms of TMS/ED/TADP ≈ 294 ms of CPU per transaction ÷ 8 cores ≈ **27 TPS absolute**,
~16–20 TPS realistic. If measurements land far below that, suspect a singleton (watch
per-container CPU) or the O(R²) typology fan-in.

**Scale-out note:** horizontal scaling is NATS queue groups, and the queue group **is
`FUNCTION_NAME`**. Replicas must **share** `FUNCTION_NAME` to shard; different names mean
every replica gets every message — duplicated work, not scaling.

---

## 7. Deliverable — the report template

Report per configuration tested:

1. **Headline:** *"Sustains N TPS (transaction pairs/s) at L2 p95 < 200 ms with L3 ≥ 99.9 %."*
2. **The curve:** achieved TPS vs L2 p50/p95/p99 **and L3 on the same x-axis** — the
   divergence between L1 and L2/L3 is the story.
3. **Stage attribution** at the knee: stacked TMS / ED / rules / typology / TADProc, plus
   the unattributed residual (§4.1).
4. **Top-10 rules by p95** — `007`, `075`, `074` lead today at 19.1 / 14.7 / 13.5 ms avg.
5. **Saturation evidence:** which resource hit its limit, with the counter that proves it.
6. **Loss forensics** where L3 < 100 %: leaked-key `SCARD` distribution
   (`=34` → TP-side; `<34` → rule/NATS-side), and the matching error counts from logs.
7. **Caveats**, explicitly: `uint32` 4.295 s wrap; all-random vs hot accounts; closed-loop
   generator; and the data volume the run started from.

---

## 8. Known limitations of this method

- **Newman is closed-loop.** Each worker waits for a response before sending again, so the
  harness ramps *concurrency* and reports the resulting TPS. It cannot hold a fixed arrival
  rate, and closed-loop generators **mask overload** by slowing down instead of queueing.
  Sufficient to locate a knee; not sufficient to characterise behaviour beyond it. Once L3
  is fixed, re-verify with an **open-loop** driver (`k6` or `vegeta`) over the same
  pre-generated payloads. Keep Newman as the functional-correctness and payload-fidelity
  tool — it owns the authoritative ISO 20022 message shapes.
- **Timing tails above 4.295 s are truncated** by the `uint32` wrap. The observed typology
  p99 (4 146 ms) and max (4 289 ms) sit on that boundary and are lower bounds.
- **One load generator on `.34`** shares a host with Postgres. At these rates the DB is
  nearly idle, and critically it does not contend with the app tier under measurement — but
  if the ramp pushes past ~50 TPS, move the generator to a dedicated host. **Never generate
  load on `.32`.**
- **The rig is a single 8-core VM.** Upstream's 2 496 FTPS figure used ~30 nodes of 32 vCPU
  with 400 TP pods. Results here characterise *this* deployment, not Tazama's ceiling.
- **No PostgreSQL-era baseline exists upstream to compare against** — this is the first one.
