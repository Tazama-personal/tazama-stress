# Tazama tuning guide — reproducing 48 txn/s

Every change that took this deployment from unusable to **48 transactions/second at an
average TMS→TADProc round trip under 200 ms with 100 % completion**, on realistic per-account
history — certified across 3 independent 45-second repeats.

Derived from 17 measured items in `items/`. Each step below is one item with its own
evidence folder.

---

## 0. The hardware (unchanged throughout)

| host | role | vCPU | RAM | notes |
|---|---|---|---|---|
| `10.10.80.32` | Tazama core — TMS, ED, TP, TADP, EF, admin, 33 rules, NATS, Valkey, Hasura | **16** | **31 GiB** | the CPU wall |
| `10.10.80.34` | PostgreSQL 18.4 | **16** | **31 GiB** | 81 % idle at peak |
| `10.10.80.41` | Elasticsearch, Kibana, apm-server | 6 | 7 GiB | never resized; not on the txn path |

RHEL 8.10, VMware, Xeon E5-2683 v4 @ 2.10 GHz. Tazama 3.0.0, 33 rule processors + `EFRuP`
under one typology, `pacs.002` triggering the fan-out.

**The hardware did not change between the best and worst results.** Everything below is
configuration, indexing and one measurement-methodology fix.

---

## 1. Results

| workload | max TPS at avg < 200 ms | lossless |
|---|---|---|
| **Realistic** (`--hot-accounts 50`, ~109 txn/account) | **48 txn/s** — certified 3/3 | 84 txn/s |
| Synthetic (fresh random account per txn) | 84 best-observed / 72 reproducible | 108 txn/s |

**Quote 48.** Two corrections are baked into that number:
1. The synthetic figure is inflated ~30× because history-scanning rules found no history to
   scan (see §5.2).
2. An earlier 60 came from a single 30-second sample and **failed 3 of 3** when repeated at
   45 s (284 / 2 487 / 6 151 ms). Near the knee this system is bimodal; short samples catch it
   in the good mode.

At 48 txn/s across three runs: round trip mean **84–180 ms**, completion **100 %**. Loss is
never the limit — the system stays lossless to 84 txn/s; latency is what breaks.

Starting point on the same hardware and gate: **14 txn/s.**

---

## 2. Instrumentation to add first

Without this you cannot measure the thing that matters. Additive, non-breaking — the app's
inserts name their columns explicitly, so defaulted columns are safe:

```sql
-- on 10.10.80.34
ALTER TABLE raw_history.pacs002 ADD COLUMN ingest_at  timestamptz DEFAULT clock_timestamp();
ALTER TABLE raw_history.pacs008 ADD COLUMN ingest_at  timestamptz DEFAULT clock_timestamp();
ALTER TABLE evaluation         ADD COLUMN written_at timestamptz DEFAULT clock_timestamp();
CREATE INDEX idx_eval_written_at ON evaluation (written_at);
```

**Round trip = `evaluation.written_at − pacs002.ingest_at`** per individual transaction —
TMS persisted the pacs.002 → TADProc persisted the verdict. Both stamps come from the same
PostgreSQL clock, so the figure carries no host clock skew.

Tazama also stamps its own nanosecond per-stage times into every evaluation document
(`report.metaData.prcgTmDP`, `prcgTmED`, `tadpResult.prcgTm`,
`typologyResult[0].prcgTm`, and per-rule `ruleResults[].prcgTm`). Divide by 1e6 for ms.
⚠ All are proto `uint32` — **they wrap at 4 294.967 ms**, so treat long tails as lower bounds.

---

## 3. The changes, in the order that matters

### 3.1 Turn APM off on the transaction path — biggest config win, 28×

```bash
# env/tp.env, ed.env, tadp.env, event-flow.env, admin.env
APM_ACTIVE=false
```
Then **recreate** (not restart — `env_file` changes need `docker compose up -d`).

TP handles 34 messages per transaction and its span names interpolate transaction IDs, so
span cardinality is unbounded at 100 % sampling, shipped to a host with 348 MB free. With
`APM_ACTIVE=false` the wrapper makes `startTransaction`/`startSpan` into `() => null` no-ops
and the agent never loads — genuinely free. `prcgTm` stamps keep working, so per-stage
attribution is not lost.

At 24 txn/s this cut round trip **971 → 35 ms**.

### 3.2 Give the Typology Processor real workers — 3×

```bash
# env/tp.env
MAX_CPU=8
```
TP was pegged at 231–252 % against a 200 % two-worker cap at only 10 txn/s. Forked workers
join the same NATS queue group (the group name *is* `FUNCTION_NAME`), so messages shard
rather than duplicate; fan-in state lives in Valkey so any worker can handle any transaction.

Verify: `docker top tazama-tp-1 | grep -c node` → 9 (1 primary + 8 workers).

### 3.3 Enable TP's local config cache — typology 2455 → 7 ms

```bash
# env/tp.env
LOCAL_CACHE_ENABLED=true
LOCAL_CACHETTL=300
```
With the flag false, `frms-coe-lib` never creates the NodeCache, so **every rule-result
message issues a live `SELECT` for typology config** — 34 per transaction, ~800/sec at
24 txn/s, for a value that never changes between deployments.

**Do not apply this to ED/TADP/EF** — measured, and it regressed there (see `FAILURES.md`).

### 3.4 Stop NATS trace-logging every message

```yaml
# docker-compose.base.infrastructure.yaml
nats:
  command: ["-m", "8222"]      # was ["-DVV"]
```
`-D` is debug and `-VV` doubled protocol trace, so the broker logged a line for **every
message it routed** — ~1000 lines/sec at 14 txn/s, consumed by nothing. `-m 8222` also makes
`/varz` and the slow-consumer counters readable, which they never were before.

⚠ Recreating the broker drops all client connections. **Wait ~60 s** for the 44 services to
re-subscribe before trusting any measurement — a check run 12 s after showed spurious
pacs.008 500s that were gone a minute later.

### 3.5 Raise the connection ceiling — buys correctness, not speed

```sql
ALTER SYSTEM SET max_connections = 600;   -- was 100, then 200
-- restart postgres
```
Tazama sets **no pool sizing anywhere**, so node-postgres defaults apply: `max: 10` per pool
**per process**, with `connectionTimeoutMillis: 0` (an unbounded acquire queue, which is why
starvation shows as latency rather than errors). Demand is structural:

| service | pools | workers | connections |
|---|---|---|---|
| 33 × rule processor | 3 each | 1 | 990 |
| typology-processor | 1 | 8 | 80 |
| event-adjudicator | 2 | 4 | 80 |
| event-director | 1 | 4 | 40 |
| tms-service | 2 | 2 | 40 |
| **potential total** | | | **≈ 1 240** |

Exhaustion has one unmistakable signature — three counters agree exactly: missing
evaluations == leaked Valkey fan-in sets (`type=set, ttl=-1`) == `too many clients` errors.
**PgBouncer in transaction mode is the production-grade fix**; 600 backends on 16 cores
carries real overhead.

### 3.6 Fix the planner's view of the world

```sql
ALTER SYSTEM SET effective_cache_size    = '24GB';  -- was 4 GB
ALTER SYSTEM SET random_page_cost        = 1.1;     -- was 4 (spinning-disk default)
ALTER SYSTEM SET effective_io_concurrency = 200;
SELECT pg_reload_conf();                            -- no restart needed
```
The whole database is **1.2 GB** against `shared_buffers` of 4 GB — everything is already in
RAM. But the planner was told cache was tiny and random reads expensive, biasing it **toward
sequential scans**: the exact pathology fixed rule-by-rule in the next step. This is the
structural version of those fixes.

### 3.7 Index the JSONB paths the rules actually query — the single biggest win

**This is the most important step.** Three rules filter `pacs008` on a raw JSONB path with no
index, full-scanning a 192 k-row table **once per transaction**:

```sql
-- rules 074 / 075
CREATE INDEX idx_pacs008_dc_dbtracctid
  ON pacs008 ((document->'DataCache'->>'dbtrAcctId'), tenantid);

-- rule 007  <-- the dominant cost on realistic data
CREATE INDEX idx_pacs008_jsonb_e2eid
  ON pacs008 (((document -> 'FIToFICstmrCdtTrf' -> 'CdtTrfTxInf' -> 'PmtId' ->> 'EndToEndId')), tenantid);

ANALYZE pacs008;
```

| | before | after |
|---|---|---|
| rule 074/075 predicate | Seq Scan, 4 153 buffers, 124 ms | Index Scan, 3 buffers, **0.186 ms** (667×) |
| rule 007 predicate | Parallel Seq Scan, 25 615 buffers, 273 ms/worker | Index Scan, 3 buffers, **0.121 ms** |

On realistic data rule-007 alone went **1942 ms → 8.8 ms (220×)**, and end-to-end at 48 txn/s
went **62 983 → 52.4 ms (1202×)**.

> **Preferred long-term fix:** `pacs008` already carries indexed generated columns
> (`debtoraccountid`, `creditoraccountid`, `endtoendid`). The rules should filter those
> instead of the JSONB paths — rules **028** and **078** already do, on this very table, so
> the correct idiom exists in the codebase. That needs a code change; the expression indexes
> above achieve the same plan with none. **Worth filing upstream.**

### 3.8 Do not add indexes speculatively

Two indexes added on reasoning alone turned out unused and were dropped:
`idx_ah_destination_tenant` (1 scan — my own EXPLAIN probe) and `idx_pacs008_dc_cdtracctid`
(0 scans, 11 MB of write amplification). **Always confirm with `pg_stat_user_indexes`
afterwards.** An `EXPLAIN` on a query you invented proves nothing.

---

## 4. Final configuration

| setting | value |
|---|---|
| TP `MAX_CPU` | **8** |
| ED / TADP `MAX_CPU` | 4 *(no measured benefit; harmless)* |
| TMS `MAX_CPU` | 2, image `3.0.0-optimized` |
| NATS command | `["-m","8222"]` |
| `APM_ACTIVE` | **false** everywhere on the txn path |
| TP `LOCAL_CACHE_ENABLED` | **true** |
| ED / TADP / EF `LOCAL_CACHE_ENABLED` | false |
| `max_connections` | 600 |
| `shared_buffers` | 4 GB |
| `effective_cache_size` | **24 GB** |
| `random_page_cost` | **1.1** |
| pacs008 expression indexes | `idx_pacs008_dc_dbtracctid`, `idx_pacs008_jsonb_e2eid` |
| `NODE_ENV` | `dev` — deliberately unchanged, see `FAILURES.md` |

---

## 5. How to measure it (this part is not optional)

### 5.1 Run the generator on `.34`, never on `.32`

| from | RTT | TMS response |
|---|---|---|
| developer workstation | 14.8 ms ±14.6 jitter | 43.7 ms |
| `10.10.80.34` | **0.43 ms** | **4.4 ms** |

Against a 200 ms SLA, 15 ms of jittery RTT is 7 % of the budget and the jitter alone exceeds
the entire Event Director stage. `.34` is the DB host but sits at 81 % idle and — critically —
does not contend with the app tier under measurement.

### 5.2 Always use realistic history

```bash
HOT_ACCOUNTS=50 RATES="48 60 72 84" DUR=30 DRAIN=60 \
  bash _lib/sweep.sh item-NN-name "label"
```

**This single flag changes the answer by ~30×.** Without it every transaction gets a fresh
random account, per-account history stays at ~1 row, and the history-scanning rules that
dominate this platform have nothing to scan. It hid the real bottleneck for 12 items.

### 5.3 Use an open-loop driver

Newman is closed-loop — a worker waits for a response before sending again, so it can never
hold a fixed arrival rate and always drives the system into overload. `loadgen/rate-driver.js`
fires on a fixed schedule regardless of response timing, which is what an arrival process
actually looks like. Keep Newman for functional correctness and payload fidelity: it owns the
authoritative ISO 20022 message shapes (the harness reuses Tazama's own `utils` library, so
payloads are byte-identical to the official collection).

### 5.4 Gate on three lenses, not one

| lens | what it is | behaviour |
|---|---|---|
| Ingest latency | POST → HTTP 200 from TMS | **stays green far past collapse — a decoy** |
| **End-to-end round trip** | TMS → TADProc verdict | the real SLA |
| **Completion ratio** | evaluations ÷ submitted | **breaks first, and silently** |

Demonstrated: 27 txn/s with every response `200 OK` under 300 ms while **82 % of transactions
never produced a decision.**

### 5.5 Certify properly before quoting

Near the knee this system is **bimodal** — it either keeps up (~100 ms mean) or tips into
backlog and runs to seconds. The same 72 txn/s measured 96.5 / 213 / 113 / 341.9 ms across
four sweeps. A single 30-second sample locates a knee; it cannot certify a rate.
**Use 3 × 5-minute runs at a fixed data volume and take the worst case.** This was finally
done in item-17 and it moved the answer from 60 down to 48 — going from 30 s to 45 s samples
was enough to break 60 three times over, so even 48 may be optimistic.

Also: never start a sweep within ~2 minutes of an overload probe, and record
`pacs002_rows_before` every run — rule cost is history-sensitive, so a growing table biases
later runs downward.

---

## 6. Where the ceiling is now, and what would move it

At 96 txn/s (synthetic) host `.32` was at **14 % idle with a run queue of 75**, load spread
across all 44 containers, **no single service at its worker cap**. Postgres had plenty of
headroom (243 % CPU, 152/600 connections, host 81 % idle). This is a genuine CPU wall.

Per-transaction cost after all fixes: Σ34 rules **172.7 ms** · typology 3.8 · dataprep 4.2 ·
TADProc 5.6. Rules are flat at 5.6–8.8 ms each — **no outlier left.**

Ranked by expected value:

1. **More vCPU on `.32`.** Cheapest and most certain. Sharding proved that offloading works;
   it just cannot cross a network hop (see below).
2. **Named prepared statements.** Only **1 of 33** rules uses one; the other 32 re-plan on
   every execution, 34× per transaction. Observed planning times of 1.7–2.9 ms against
   execution times of 0.16–0.19 ms suggest planning may dominate by 10–16× — plausibly ~300 %
   of a CPU. **Most promising untested lever.**
3. **Fix the 28-rule `::timestamptz` casts** — but normalize `credttm` first: 1 000 rows are
   `+05:00` format against 192 319 `Z`, so text comparison is currently *incorrect*.
4. **Fewer rules per typology** — rule count drives both the 34-way fan-out and TP's O(R²)
   fan-in quadratically. Business decision.
5. **Second host with a NATS cluster node.** A pure rule farm on `.34` was measured and
   **lost**: it freed `.32` (idle 14 → 41 %) but every rule message then cost two cross-host
   NATS hops, and 60 txn/s went 82.5 → 247.7 ms. The broker and Valkey must be local to the
   rules for this to pay off.

---

## 7. Files

| path | what |
|---|---|
| `items/CHANGELOG.md` | scoreboard — every change with a verdict |
| `items/FAILURES.md` | what didn't work, blocked items, measurement traps |
| `items/NEXT.md` | queued work in expected-value order |
| `items/item-NN-*/` | per-item README, raw evidence, metrics.json, report.html |
| `items/progress.html` | cumulative view |
| `loadgen/` | payload generator, open-loop rate driver, Newman collection |
| `items/_lib/sweep.sh` | the measurement harness (`HOT_ACCOUNTS=50`) |
| `docs/tazama-knowledgebase.md` | architecture, message flow, config reference |
| `docs/performance-test-plan.md` | methodology |
