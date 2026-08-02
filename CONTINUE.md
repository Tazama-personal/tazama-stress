# CONTINUE.md — handoff

Performance work on a Tazama 3.0.0 deployment. Read this top to bottom before touching
anything; several of the obvious moves have already been tried and measured, and two of the
numbers you'll find elsewhere in the repo were wrong before being corrected.

Last worked: **2026-08-02** (third session).

> **Session 3 starts at `items/ROADMAP.md`.** It carries the iteration plan, the new
> per-service instrumentation, and the reason item-28 is inconclusive rather than a
> negative result. Session 2's tracker is `OPTIMIZATION-PLAN.md`.
>
> **Rig access is currently down** — no node on the tailnet advertises `10.10.80.0/24`
> any more, so all three hosts are unreachable on every port. See §2.

---

## 1. Where things stand

> **⚠️ SUPERSEDED — read `OPTIMIZATION-PLAN.md` first.** The certified number is now
> **84 txn/s at worst-case mean 104.6 ms**, not 48. Four configuration changes landed after the
> text below was written: `NODE_ENV=production` on the rule tier, `LOG_LEVEL=error` platform-wide,
> Postgres `jit=off`, and Valkey `--loglevel notice`. The `NODE_ENV` section in §6 of this file is
> **wrong** — see below.

**Certified throughput: 84 transactions/second**, worst-case mean TMS→TADProc round trip
**104.6 ms**, 100 % completion, verified 3 × 45 s on 261–277 k pacs002 rows
(`items/item-27-final-certify/`).

Previous certification in this file was 48 txn/s; baseline was 14. So ~6× from configuration,
indexing and measurement discipline. **The hardware still never changed.**

| workload | max TPS @ avg < 200 ms | lossless |
|---|---|---|
| **Realistic** (`HOT_ACCOUNTS=50`) | **84** — certified 3/3 @ 104.6 ms | 108 |

**90 txn/s is bimodal and does NOT certify** — 2 of 3 runs pass (~138 ms), 1 blows out to
1 080 ms. 96 failed 3/3 (222 / 235 / 208 ms). Do not quote either.

Loss is still never the limiting factor — lossless to 108 txn/s. **Latency is what breaks.** The
bottleneck is still CPU on `10.10.80.32`.

### The `NODE_ENV=production` note in §6 and `FAILURES.md` is WRONG

Both claim production mode buys nothing because `env_file` parsing leaves `LOG_LEVEL=info"` with a
trailing quote, making logging a platform-wide no-op. **Verified false on the live containers:**
the value is a clean `LOG_LEVEL=info` (compose *does* strip the quotes in `LOG_LEVEL='info'`). So
`case 'info'` matched, `this.log` was a live function, and `NODE_ENV=dev` bound it to
**synchronous `console`** (`frms-coe-lib/src/services/logger.ts:114`).

That mattered a lot: `rule-executer/src/controllers/execute.ts:20,41` logs on **every rule
invocation** — 66 blocking writes per transaction in the rule tier alone, ~4 800/sec at 48 txn/s,
with 13 GB of unrotated container logs accumulated (TP 2.3 GB, ED 1.1 GB, TMS 660 MB).
Fixing logging took 48 → 72 txn/s.

**Caveat that cost real time:** `NODE_ENV=production` makes `REDIS_AUTH` **required**
(`CreateStorageManager(..., requireAuth)` → `redis.config.ts:22`), and Valkey on this deployment
has **no password** with `REDIS_AUTH=` empty. Flipping it broke TMS/ED/TP/TADP/EF. The 33 rules are
unaffected (`rule-executer.env` has no `REDIS_AUTH`; the rule tier only opens Postgres). Current
state: **production on the rules, `dev` on the core five**, with `LOG_LEVEL=error` achieving the
same win everywhere without needing auth.

### ⚠ Two numbers in the git history are wrong. Don't resurrect them.

- **84 txn/s** — measured on a synthetic workload where 192 365 accounts had exactly ONE
  transaction each, so the history-scanning rules that dominate this platform had nothing to
  scan. ~30× optimistic.
- **60 txn/s** — a single 30-second sample. Repeated at 45 s it failed **3 of 3**
  (284 / 2 487 / 6 151 ms). Near the knee this system is **bimodal** and short samples catch it
  in the good mode.

---

## 2. Access

Three RHEL 8.10 VMs, reachable over Tailscale (`10.10.80.0/24` via `tailscale0`):

| alias | host | role | specs |
|---|---|---|---|
| `core` | 10.10.80.32 | TMS, ED, TP, TADP, EF, admin, 33 rules, NATS, Valkey, Hasura (44 containers) | 16 vCPU / 31 GiB |
| `pg` | 10.10.80.34 | PostgreSQL 18.4 on `:15432` | 16 vCPU / 31 GiB |
| `jump` | 10.10.80.41 | Elasticsearch, Kibana, apm-server, event-sidecar, lumberjack | 6 vCPU / 7 GiB |

**Use the prepared SSH config** — key auth, one multiplexed connection per host:

```bash
ssh -F ~/.ssh/config.tazama core 'hostname'
scp -F ~/.ssh/config.tazama file pg:/tmp/
```

> **Do not open a new SSH session per metric sample.** Doing that tripped port-22 rate limiting
> and locked us out of `.32`/`.34` for ~15 minutes. `ControlMaster` in that config reuses one
> connection; a whole measurement run should cost 3 handshakes, not hundreds.

> **Currently broken (2026-08-02).** `tailscale status --json` shows **no peer advertising
> `10.10.80.0/24`** — the subnet router is gone from the tailnet, not merely offline — and
> the local prefs have `RouteAll=false` (accept-routes off) with an exit node engaged.
> Both need fixing before anything here can be measured:
> ```bash
> tailscale status --json | python3 -c "import json,sys; d=json.load(sys.stdin); \
>   print([(p['HostName'], p['Online'], p.get('AllowedIPs')) for p in d['Peer'].values() \
>          if any(i.startswith('10.10.80') for i in (p.get('AllowedIPs') or []))])"
> tailscale set --accept-routes    # necessary, but not sufficient without a router
> ```

**Connectivity is unreliable.** The Tailscale subnet route for `10.10.80.0/24` dropped twice
mid-session. Signature: *all three hosts unreachable on **every** port including app ports*,
while general internet works. That's the subnet router, not SSH. Distinguish it from the rate
limit (which blocks only port 22 and leaves app ports open):

```bash
for h in 32 34 41; do printf "10.10.80.%s:22 " $h
  timeout 6 bash -c "cat </dev/null >/dev/tcp/10.10.80.$h/22" 2>/dev/null && echo OPEN || echo BLOCKED; done
curl -s -o /dev/null -m 6 -w "app .32:5000 -> %{http_code}\n" http://10.10.80.32:5000/
```

**Security note:** a GitHub PAT was pasted in plaintext into the chat during this work. It was
**not used** (the environment already has working `gh` auth via `GH_TOKEN`). If it hasn't been
revoked yet, it should be, at github.com/settings/tokens.

---

## 3. Current configuration (this is the certified-48 state — don't drift from it silently)

| setting | value | why |
|---|---|---|
| TP `MAX_CPU` | **8** | it was pegged at its 200 % two-worker cap |
| ED / TADP `MAX_CPU` | 4 | no measured benefit, harmless, left in place |
| TMS `MAX_CPU` | 2, image `tms-service:3.0.0-optimized` | applied outside this exercise |
| NATS command | `["-m","8222"]` | was `-DVV` (debug + double trace on every message) |
| `APM_ACTIVE` | **false** on all txn-path services | biggest config win, 28× |
| TP `LOCAL_CACHE_ENABLED` | **true** | typology 2455 → 7 ms |
| ED / TADP / EF `LOCAL_CACHE_ENABLED` | **false** | same change *regressed* there |
| `max_connections` | 600 | bought completion, not latency |
| `shared_buffers` | 4 GB | whole DB is only 1.2 GB |
| `effective_cache_size` | **24 GB** | was 4 GB |
| `random_page_cost` | **1.1** | was 4 (spinning-disk default) |
| `NODE_ENV` | **`production` on the 33 rules, `dev` on the core five** | §1 — `REDIS_AUTH` blocks the rest |
| `LOG_LEVEL` | **`error`** on all 6 txn-path env files | biggest win of session 2, 48→72 |
| Postgres `jit` | **`off`** | JIT is charged during planning; planning already exceeded execution |
| Valkey command | **`--loglevel notice`** (was `verbose`) | same class as the NATS `-DVV` win |
| load generator host | **`.41` jump** (was `.34`, the DB host) | 0.468 ms RTT, and stops the generator competing with Postgres |

Indexes added (all still in place):
```sql
-- raw_history
idx_pacs008_dc_dbtracctid  ((document->'DataCache'->>'dbtrAcctId'), tenantid)   -- rules 074/075
idx_pacs008_jsonb_e2eid    (((document->'FIToFICstmrCdtTrf'->'CdtTrfTxInf'->'PmtId'->>'EndToEndId')), tenantid)  -- rule 007
-- evaluation
idx_eval_written_at        (written_at)
```
Dropped as unused: `idx_ah_destination_tenant`, `idx_pacs008_dc_cdtracctid`, `idx_tr_cre_dt_tm`.

Instrumentation added (additive, safe — app inserts name their columns):
```sql
raw_history.pacs002.ingest_at  timestamptz DEFAULT clock_timestamp()
raw_history.pacs008.ingest_at  timestamptz DEFAULT clock_timestamp()
evaluation.written_at          timestamptz DEFAULT clock_timestamp()
```

Verify the state before measuring:
```bash
ssh -F ~/.ssh/config.tazama core 'for c in tazama-tp-1 tazama-ed-1 tazama-tadp-1; do
  printf "%-14s %s\n" $c "$(docker inspect $c --format "{{json .Config.Env}}" | tr "," "\n" \
    | grep -oE "\"(MAX_CPU|APM_ACTIVE|LOCAL_CACHE_ENABLED)=[^\"]*" | tr -d "\"" | tr "\n" " ")"
done; echo "nats=$(docker inspect tazama-nats-1 --format "{{json .Args}}") up=$(docker ps -q|wc -l)"'
```
Expect: TP `MAX_CPU=8 APM_ACTIVE=false LOCAL_CACHE_ENABLED=true`, nats `["-m","8222"]`, 44 up.

---

## 4. The metric, and how to measure

**Round trip = one transaction's latency**, TMS → TADProc:
`evaluation.written_at − raw_history.pacs002.ingest_at` for that single `MsgId`. Both stamps
come from the same PostgreSQL clock, so the figure is immune to host clock skew. Percentiles
are across individual transactions, never averaged windows.

**Gate:** average round trip < 200 ms **and** completion ≥ 99.9 %.

### Run a measurement

```bash
cd tazama-stress/items
HOT_ACCOUNTS=50 RATES="84 90" DUR=45 DRAIN=60 \
  bash _lib/sweep.sh item-NN-your-change "label"
node _lib/report.js item-NN-your-change item-00-baseline
node _lib/progress.js .
```

**`sweep.sh` changed in session 2 — three things to know:**

1. **`LGHOST` is now separate from `PG`** and defaults to `jump` (`.41`). `PG` is still where
   evidence is read from. The generator no longer runs on the database host.
2. **The warm-up is now `WARM_RATE=10 WARM_DUR=12`** (~120 transactions), not 2. The old
   2-transaction warm-up meant the **first rate stage of every sweep was the worst and broke
   monotonicity** (item-20: 48 → 128.7 ms but 60 → 58.2 ms). Measured stages now start past the
   warm-up's payload range so no payload is ever sent twice.
3. **Stale `runs/rate_*.json` are deleted before each run.** Previously a failed rate stage let the
   collector silently harvest an *earlier run's* file and report it as this run's result.

- **`HOT_ACCOUNTS=50` is mandatory.** Without it the generator mints a fresh account per
  transaction, per-account history stays at ~1 row, and the dominant cost vanishes. This single
  flag changes the answer by ~30× and it hid the real bottleneck for 12 items.
- Load generator runs on `pg` (`/opt/tazama-loadgen`) — 0.43 ms RTT versus 14.8 ms ±14.6 jitter
  from a workstation. **Never generate load on `core`**; that's the system under test.
- The driver (`loadgen/rate-driver.js`) is **open-loop** — fixed arrival schedule regardless of
  response timing. Newman is closed-loop and can only ever drive the system into overload; it's
  kept for payload fidelity (it reuses Tazama's own `utils` library, so payloads are
  byte-identical to the official collection).

### Recover a run whose load succeeded but whose evidence collection failed
```bash
bash _lib/recollect.sh item-NN-your-change "36 48 60"
```

### Certify before quoting anything
```bash
for run in 1 2 3; do
  HOT_ACCOUNTS=50 RATES="36 48 60" DUR=45 DRAIN=60 \
    bash _lib/sweep.sh item-NN/run$run "cert run $run"
done
```
Take the worst case. **This is not optional** — it's what moved the answer from 60 to 48.

---

## 5. Read these before doing anything

| file | what |
|---|---|
| `docs/tuning-guide.md` | the reproducible recipe: every change, in dependency order, with exact SQL/env |
| `items/CHANGELOG.md` | scoreboard — 18 rows, each with a verdict and what it bought |
| `items/FAILURES.md` | **what didn't work, what's blocked, and 8 measurement traps** |
| `items/NEXT.md` | queued work in expected-value order |
| `items/item-NN-*/` | per-item README + `evidence/` + `metrics.json` + `report.html` |
| `docs/tazama-knowledgebase.md` | architecture, message flow, config reference |
| `docs/performance-test-plan.md` | methodology |

---

## 6. What to do next, in priority order

### #1 — Named prepared statements (highest value, needs code)

**This is the confirmed bottleneck.** Measured directly, same query:

| | planning | execution |
|---|---|---|
| unnamed (re-plans every call) | **1.63–1.84 ms** | ~1.3 ms |
| prepared (plan cached) | **0.15–0.20 ms** | ~1.3 ms |

**Planning costs more than the query.** 32 of 33 rules use unnamed statements, so at 48 txn/s ×
34 rules ≈ 1 630 queries/sec × 1.6 ms ≈ **260 % of a CPU on planning alone** — matching the
243–289 % Postgres was measured at.

The fix is a `name:` on each rule's query object, exactly as `rule-011`'s deployed fork already
does:
```ts
const queryResult = await databaseManager._eventHistory.query<QueryResult>({
  name: 'rule-011-creditor-history',
  text: queryString,
  values: [...],
});
```
Mechanical — the SQL is a module-level constant in nearly every rule. **Two exceptions need
care:** `rule-008` mutates `query.text` with a conditional `LIMIT` (needs two names, or always
bind the limit), and `rule-078` switches text on `process.env.QUOTING` (two names, or pick one
at startup since the env var is fixed per process).

Sources are checked out locally at `/home/sohaib/Documents/frms/FST-performance/frmscoe/rule-XXX/`.
**The org is `frmscoe`, NOT `tazama-lf`** (which only has 901/902). Deployed images are
`tazamaorg/rule-XXX:3.0.0`; the local checkouts sit at tag `v4.0.0` but `v3.0.0` is what's
deployed and the SQL was verified byte-identical for rule-074. Building a custom image is
proven possible — `tms-service:3.0.0-optimized` already exists.

**Suggested approach:** rebuild ONE rule with the fix, measure it in isolation via its `prcgTm`,
then decide whether to do all 32.

> **Already tested and it does NOT work:** dropping near-dead indexes to reduce planner work.
> Planning went 1.75 → 1.70 ms — noise. Planning cost is inherent to query complexity, not
> index count.

### #2 — More vCPU on `core` (cheapest certain win)

`.32` measured **14 % idle with a run queue of 75** at peak, load spread across all 44
containers with **no single service at its worker cap**. A genuine CPU wall. Per-transaction
cost after all fixes: Σ34 rules **172.7 ms** · typology 3.8 · dataprep 4.2 · TADProc 5.6.
Rules are flat at 5.6–8.8 ms each — no outlier left to hunt.

`.34` (postgres) is 81 % idle at peak, so it needs nothing.

### #3 — Normalize `credttm`, then remove the 28-rule casts

28 of 31 rules write `CreDtTm::timestamptz <= $2::timestamptz`, which is non-sargable on an
indexed text column. **Removing the cast today would be a correctness bug:**

| length | rows | example |
|---|---|---|
| 24 | 192 319 | `2026-07-29T12:28:01.413Z` |
| **25** | **1 000** | **`2026-06-06T01:09:57+05:00`** |

Text order ≠ chronological order across those formats. Normalize first. And it can't be fixed
with a generated column or index expression — `text::timestamptz` is STABLE, not IMMUTABLE, so
Postgres rejects it in both.

### #4 — PgBouncer

600 Postgres backends on 16 cores carries real snapshot/context-switch overhead. Transaction
pooling would let `max_connections` come back down. **Caution: transaction-mode pooling breaks
named prepared statements**, so sequence this *after* deciding on #1 — the two interact.

### #5 — Lower value

- **Fewer rules per typology** — rule count drives both the 34-way fan-out and TP's O(R²) fan-in
  (595 protobuf decodes/txn) quadratically. Business decision, large effect.
- **TP's O(R²) fan-in** — largest theoretical win, but TP now measures 3.8 ms so it's no longer
  the constraint.
- **Resize `.41`** (6 vCPU / 7 GiB, 348 MB free) before ever running APM at rate.
- Reclaim ~4.5 GB on `.32` (`docker system prune --volumes` — check the 2 active volumes first).

---

## 7. Traps that will bite you

1. **Synthetic data hides the real bottleneck.** Always `HOT_ACCOUNTS=50`.
2. **Near the knee the system is bimodal** — the same 72 txn/s measured 96.5 / 213 / 113 /
   341.9 ms across four sweeps. 30 s samples locate a knee; they cannot certify a rate.
3. **Data volume grows during testing** (3 k → 96 k+ rows over this exercise) and rule cost is
   history-sensitive, so later runs sit on a harder system. `metrics.json` records
   `pacs002_rows_before` — check it when comparing.
4. **Never start a sweep within ~2 min of an overload probe.** Doing so once produced a totally
   bogus result (kept as `item-10.../evidence-CONTAMINATED/`).
5. **After recreating NATS, wait ~60 s** for all 44 services to re-subscribe. A check 12 s later
   showed spurious pacs.008 500s that were gone a minute after.
6. **`env_file` changes need `docker compose up -d` (recreate)**, not `docker restart` — restart
   reuses the baked-in environment and silently changes nothing. Use `_lib/apply-env.sh`.
7. **Verify every index you add with `pg_stat_user_indexes`.** Two indexes added on sound-looking
   reasoning turned out to have 1 and 0 scans. An `EXPLAIN` on a query you invented proves
   nothing about production.
8. **Fix the gate definition before quoting a progression.** Items 00–07 were originally scored
   on p95 and 08+ on mean; mixing them produced a bogus "+950 %". All items are now restated on
   the mean gate.
9. **`docker stats` memory limits are wrong on these hosts** (7.485 GiB shown vs 31 GiB real) —
   a stale value from before the vCPU/RAM hot-add. `docker info` also still reports `CPUs: 8`
   against `nproc` 16. Both cosmetic; use host-level metrics.
10. **Changes from outside this exercise silently corrupt attribution.** A TMS image swap landed
    mid-sweep once. Snapshot config at the start of every run — `_lib/sweep.sh` does this into
    `evidence/config.txt`.
11. **After recreating Valkey the cache is cold, and the next sweep's numbers are not comparable.**
    This nearly caused a good change to be rolled back: the Valkey log-level change first measured
    96 txn/s at 392 ms, looking like a clear regression. It was cold cache (TMS rebuilding
    DataCache) + first-stage warm-up + a larger dataset. Re-measured warm with an 84 anchor: fine.
    **Always anchor a sweep with a rate you have measured before**, so a shifted baseline is visible.
12. **Data volume grew 149 k → 277 k pacs002 rows (+86 %) in a single session.** Rule cost is
    history-sensitive, so results drift *worse* over a working session regardless of what you
    change. This is why 96 read 120 ms once and then failed certification 3/3 at 208–235 ms an hour
    later. Compare only across similar `pacs002_rows_before`, and re-certify the headline number at
    the current volume before quoting it.
13. **Timing tails above 4 294.967 ms are truncated.** Every `prcgTm` is a proto `uint32` in
    nanoseconds. Treat long tails as lower bounds; `4294967295` is a "never measured" sentinel.

---

## 8. Useful one-liners

```bash
# per-rule cost over the last N minutes (finds the current hotspot)
ssh -F ~/.ssh/config.tazama pg 'docker exec tazama-stack-postgres-1 psql -U postgres -d evaluation -c "
  SELECT r->>'"'"'id'"'"' rule, round(avg(((r->>'"'"'prcgTm'"'"')::numeric)/1e6),1) avg_ms
  FROM evaluation e, jsonb_array_elements(e.evaluation->'"'"'report'"'"'->'"'"'tadpResult'"'"'->'"'"'typologyResult'"'"'->0->'"'"'ruleResults'"'"') r
  WHERE e.written_at > now() - interval '"'"'20 minutes'"'"' GROUP BY 1 ORDER BY 2 DESC LIMIT 10;"'

# is anything sequential-scanning?
ssh -F ~/.ssh/config.tazama pg 'for d in event_history raw_history; do
  docker exec tazama-stack-postgres-1 psql -U postgres -d $d -c "
    SELECT relname, seq_scan, seq_tup_read, idx_scan FROM pg_stat_user_tables
    WHERE seq_tup_read > 100000 ORDER BY seq_tup_read DESC LIMIT 5;"; done'

# true Valkey fan-in leaks (each = one transaction that never produced a verdict)
ssh -F ~/.ssh/config.tazama core "docker exec tazama-valkey-1 valkey-cli EVAL \"local c=0 for _,k in ipairs(redis.call('keys','*')) do if redis.call('type',k)['ok']=='set' and redis.call('ttl',k)==-1 then c=c+1 end end return c\" 0"

# NATS health — now readable thanks to -m 8222
ssh -F ~/.ssh/config.tazama core 'curl -s http://127.0.0.1:18222/varz | python3 -c "import sys,json;d=json.load(sys.stdin);print({k:d[k] for k in [\"in_msgs\",\"out_msgs\",\"slow_consumers\",\"connections\"]})"'

# per-container CPU under load — read against each service's MAX_CPU x 100% cap
ssh -F ~/.ssh/config.tazama core 'docker stats --no-stream --format "{{.CPUPerc}} {{.Name}}" | sort -hr | head -8'
```

---

## 9. Diagnostic pattern worth reusing

The single most useful heuristic from this exercise:

> **High latency + every measured stage small + no resource saturated ⇒ the cost is in-process
> work your instrumentation doesn't measure.** Look at agents and exporters, not CPU or the
> database.

That's how APM was found: round trip was 971 ms while all `prcgTm` stages summed to 212 ms
(78 % unattributed) and *nothing* was saturated — host 58 % idle, Postgres 83 % of one core,
75–98 of 600 connections, Valkey 0–1 ms. Turning APM off cut it to 35 ms.

The complementary pattern: **when one stage dominates, check whether the query is scanning.**
rule-007 at 1942 ms was a JSONB-path predicate full-scanning a 192 k-row table — 94 % of all
rule CPU, and completely invisible until the workload was made realistic.
