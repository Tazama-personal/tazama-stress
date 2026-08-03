# CONTINUE.md — handover

Performance work on a Tazama 3.0.0 deployment. **Read this top to bottom before touching
anything.** Most of the obvious ideas have been tried and measured; roughly half of them
failed, and several numbers in the git history were wrong before being corrected. The
failures are recorded on purpose — they are the most valuable part of this document.

Last worked: **2026-08-03** (session 3).

---

## 1. The number

**Certified throughput: 96 transactions/second.** Worst-case mean TMS→TADProc round trip
**110.8 ms**, 100 % completion, verified over three repeat runs
(`items/item-39-certify-96/run{1,2,3}`) on a **286 k-row** pacs002 dataset.

| | txn/s | worst-case mean | notes |
|---|---|---|---|
| original baseline | 14 | — | start of all this work |
| end of session 2 | 84 | 104.6 ms | on 261 k rows |
| **now** | **96** | **110.8 ms** | on 286 k rows with ~3× the account cardinality |

84 also got much cheaper: **84.8 ms** worst case now, against 104.6 ms in session 2.

**108 txn/s fails** (5431 ms). It is lossless — 100 % completion, zero leaks — so latency
is what breaks, not correctness.

> **96 previously failed certification.** Session 2 measured it at 120 ms once, then
> 208 / 235 / 222 ms on three repeats, and wrote "do not quote" into the handover. It now
> passes the same gate. This is why single samples are never quoted here — see §6.

---

## 2. What actually changed in session 3

Two changes are deployed and both are **live only as in-container shims**. Read §4 before
you run anything, or a routine `docker compose up -d` will silently undo them.

### The Postgres connection pool was unbounded — this was the ceiling

Two sessions and 36 items treated the ceiling as a CPU wall on `10.10.80.32`. It was not.
At the rate that failed, **nothing was saturated**: TP at 264 % of an 800 % cap, NATS at
51 % of 100 %, host 69.8 % busy, run queue 1.

Sampling `pg_stat_activity` every 5 s through a 72 txn/s ramp found it:

```
00:43:16 |  10 conns |  1 active |   1 idle | max 600
00:43:28 | 602 conns |  3 active | 581 idle | max 600   <-- at the cap
00:43:34 | 148 conns |  2 active | 138 idle | max 600
```

**581 of 602 connections idle while three did work.** `frms-coe-lib` builds every pool as
`new Pool(conf)` with no `max`, so node-postgres uses its default of **10 per pool**. A
rule opens three pools (configuration, event_history, raw_history) → 30 per rule → ~990
across the 33-rule tier, before the core services and their worker clusters, each of which
builds its own pools. Idle connections expire after 10 s, so every rate stage following a
drain re-opened them all at once and hit the wall.

Peak *concurrent* use ever measured: **3–9**.

Bounding each pool to **4** (still ~15× measured concurrency), `max_connections` unchanged
at 600:

| rate | before | after |
|---|---|---|
| 48 txn/s | 45.0 ms | **37.0 ms** |
| 60 txn/s | 98.7 ms | **44.7 ms** |
| 72 txn/s | **3132 ms FAIL**, 99.0 %, 31 lost verdicts | **67.1 ms PASS**, 100 %, 0 |
| peak connections | 602 | **314** |

`items/item-37-pool-bound/`. Permanent fix committed to `frms-coe-lib`
`feat/performance` (`64c048f`): a shared `getPoolMax()` in all four builders, default 4,
`PG_POOL_MAX` to override. **Not published or deployed** — see §4.

### The typology processor re-decoded the whole rule set on every rule result

`addOneGetAll` issues `MULTI[SADD, SMEMBERS]` and protobuf-decodes the entire member set on
every call. With 34 rules that is Σ(1..34) = **595 decodes per transaction**, and 33 of the
34 calls threw the result away, because `evaluateTypologySendRequest` skips any typology
whose rule results are incomplete.

Fix: record with `SADD + SCARD` (one round trip, no decoding) and read the set back only
when a typology could actually be complete. Proven live with Valkey command stats, counters
reset, over 200 transactions: **SMEMBERS 35/txn → 2/txn**.

Matched A/B at 48 txn/s, both arms 100 % completion:

| | stock | perf build |
|---|---|---|
| TP CPU-ms/txn | 52.89 | **37.85** (−28 %) |
| round trip mean | 57.9 ms | **45.0 ms** |
| round trip p95 | 128.2 ms | **70.0 ms** |

`items/item-33-tp-fanin-scard/`. Committed to `typology-processor` `feat/performance`
(`bd4533c`), built and deployed as `tazamaorg/typology-processor:3.0.0-perf`.

Side effect worth knowing: under stock, **TADProc** logged 612 `too many clients` and TP
logged 0; under the perf build, TADProc logged 0. Less CPU in TP means less queueing, which
means fewer concurrent backends downstream. The fix helped a service it does not touch.

---

## 3. What was tried and did NOT work

Do not re-attempt these without reading why.

| attempt | result |
|---|---|
| **`LOCAL_CACHE_ENABLED` on the rule tier** | **Premise already true.** All 33 rules already have it, with `LOCAL_CACHETTL=300`. Cost: one `docker inspect` loop, no sweep. `items/item-29-*`. Consequence: the 243–289 % Postgres CPU from session 2 is *entirely* history queries and planning, not config lookups. |
| **networkMap payload tax** | **Refuted on size.** The active network map is **1498 bytes**; pacs002 documents average 1041. ~68 encode/decode cycles ≈ 200 KB/txn, ~17 MB/s at 84 txn/s. Real, but not the wall. |
| **TMS batched writes** | **No win, reverted.** Collapsing two sequential independent inserts into `Promise.all`. Three samples at 48 txn/s: 50.5 / 54.8 / 47.8 ms — smaller than run-to-run variance — while TMS CPU rose 8.73 → 9.81 / 9.04 in both post-change runs. TMS is CPU-bound, not waiting on Postgres, so concurrency adds a connection checkout without removing work. `items/item-32-*`. |
| **`max_connections` 600 → 1000** | **Regression, reverted.** Tried before the pool bound because it was cheap. Wrong end: demand is unbounded, TP still logged **635** exhaustion errors, and the extra backends cost ~50 % more latency at every rate on 16 cores (48 txn/s: 45.0 → 67.8 ms). It *did* remove verdict loss at 72, but not at a price worth paying. `items/item-36-*`. |
| *(from earlier sessions)* dropping near-dead indexes | Planning 1.75 → 1.70 ms. Noise. |
| *(earlier)* `structuredClone` memo of protobuf decode | Costs more than the decode. |
| *(earlier)* `NODE_ENV=production` on the core five | Requires `REDIS_AUTH`; Valkey has no password. `LOG_LEVEL=error` already captured the win. |
| *(earlier)* fire-and-forget ingestion | Moves the metric's own start stamp. Flatters the number without improving latency. |

**Half of everything tried this session was negative.** That is the expected rate. It is
only knowable because each change was measured alone.

---

## 4. Current deployed state — VERIFY THIS FIRST

```bash
cd tazama-stress/items
bash _lib/pg-poolmax.sh status        # expect: patched=39 clean=0 no-pg=6
bash _lib/rule-pg-autoname.sh status  # expect: patched=0 clean=33  (unless mid-experiment)
ssh -F ~/.ssh/config.tazama core 'docker ps -q | wc -l; docker inspect tazama-tp-1 --format "{{.Config.Image}}"'
# expect: 44   tazamaorg/typology-processor:3.0.0-perf
ssh -F ~/.ssh/config.tazama pg 'docker exec tazama-stack-postgres-1 psql -U postgres -t -A -c "show max_connections; show jit"'
# expect: 600   off
```

> ### ⚠ The two shims are invisible and destructible
> Both live in each container's **writable layer**. They survive `docker restart`. They are
> **wiped by `docker compose up -d`** (recreate). They do **not** appear in
> `docker inspect`, so `evidence/config.txt` will not show them.
>
> A routine recreate silently gives back the largest win on this rig. Run the two `status`
> commands before every sweep until `frms-coe-lib` is published and the services are
> rebuilt against it. **Making the pool bound permanent is the single highest-value piece
> of unfinished work here.**

| setting | value | why |
|---|---|---|
| **pg pool max** | **4 per pool** (shim) | §2 — the ceiling |
| **TP image** | **`3.0.0-perf`** | §2 — SCARD gate |
| TMS image | `3.0.0-optimized` | pre-existing; the session-3 TMS change was reverted |
| `max_connections` | **600** | 1000 was measurably worse |
| Postgres `jit` | off | planning already exceeded execution |
| `NODE_ENV` | `production` on 33 rules, `dev` on core five | `REDIS_AUTH` blocks the rest |
| `LOG_LEVEL` | `error` on all txn-path env files | biggest session-2 win |
| `APM_ACTIVE` | false on all txn-path services | biggest session-1 win, 28× |
| TP `MAX_CPU` / `LOCAL_CACHE_ENABLED` | 8 / true | |
| ED, TADP `MAX_CPU` / cache | 4 / **false** | cache=true regressed here (item 10) |
| rules `MAX_CPU` / cache | 1 / true | `MAX_CPU=1` means **no cluster fork** — one process per rule |
| NATS command | `["-m","8222"]` | was `-DVV` |
| Valkey command | `--loglevel notice` | |
| load generator host | `jump` (.41) | never generate load on `core` |

Indexes and instrumentation columns survived the database truncation and are all in place:
`idx_pacs008_dc_dbtracctid`, `idx_pacs008_jsonb_e2eid`, `idx_eval_written_at`,
`raw_history.pacs00{2,8}.ingest_at`, `evaluation.written_at`.

---

## 5. Access

Three RHEL 8.10 VMs over Tailscale (`10.10.80.0/24`):

| alias | host | role | specs |
|---|---|---|---|
| `core` | 10.10.80.32 | TMS, ED, TP, TADP, EF, 33 rules, NATS, Valkey (44 containers) | 16 vCPU / 31 GiB |
| `pg` | 10.10.80.34 | PostgreSQL 18.4 on `:15432` | 16 vCPU / 31 GiB |
| `jump` | 10.10.80.41 | load generator at `/opt/tazama-loadgen`, ELK | 6 vCPU / 7 GiB |

```bash
ssh -F ~/.ssh/config.tazama core 'hostname'
```

**Use that config** — it multiplexes one connection per host. Opening a session per metric
sample previously tripped port-22 rate limiting and locked out `.32`/`.34` for ~15 minutes.

**Connectivity drops regularly.** It went down twice in session 3 alone. Signature: *all
three hosts unreachable on **every** port including app ports*, while the internet works —
that is the subnet router, not SSH. Distinguish from rate limiting, which blocks only 22:

```bash
for h in 32 34 41; do printf "10.10.80.%s:22 " $h
  timeout 6 bash -c "cat </dev/null >/dev/tcp/10.10.80.$h/22" 2>/dev/null && echo OPEN || echo BLOCKED; done
curl -s -o /dev/null -m 6 -w "app .32:5000 -> %{http_code}\n" http://10.10.80.32:5000/
tailscale status --json | python3 -c "import json,sys; d=json.load(sys.stdin); \
  print([(p['HostName'],p['Online']) for p in d['Peer'].values() \
         if any(i.startswith('10.10.80') for i in (p.get('AllowedIPs') or []))] or 'NO ROUTER')"
```

It recovers on its own; just wait and re-check. Nothing is lost — the rig keeps running.

### Building and deploying code changes

Full source access to **`github.com/orgs/Tazama-personal`** (all 33 rules, the core
services, `frms-coe-lib`, helm charts). Every repo has a `v3.0.0` tag matching the deployed
`tazamaorg/*:3.0.0` images. Local clones: `/home/sohaib/Documents/frms/tazama-personal/`.

```bash
# build on core (160 GB free). GH_TOKEN is needed for the @tazama-lf packages.
tar czf /tmp/x.tgz --exclude=node_modules --exclude=.git . && scp -F ~/.ssh/config.tazama /tmp/x.tgz core:/tmp/
ssh -F ~/.ssh/config.tazama core "mkdir -p /opt/build-x && tar xzf /tmp/x.tgz -C /opt/build-x && \
  cd /opt/build-x && docker build --build-arg GH_TOKEN='$GH_TOKEN' -t tazamaorg/<svc>:3.0.0-perf ."
```

Then write a one-service override yaml and `docker compose ... up -d --no-deps <svc>`. Get
the exact compose file list from the container itself — do not guess it:

```bash
docker inspect tazama-tp-1 --format '{{index .Config.Labels "com.docker.compose.project.config_files"}}'
```

Compose service names are short (`tp`, `tms`, `ed`, `tadp`), not the repo names. Images are
**distroless** — no shell inside, so `docker exec sh` fails; use `docker cp` to inspect files.

**Nothing has been pushed to the org.** Branches `feat/performance` exist locally in
`typology-processor` (`bd4533c`), `frms-coe-lib` (`64c048f`) and `tms-service` (`98f7f1d`,
the reverted change — do not deploy it).

---

## 6. The metric, and how to measure

**Round trip = one transaction's latency**, TMS → TADProc:
`evaluation.written_at − raw_history.pacs002.ingest_at` for that `MsgId`. Both stamps come
from the same PostgreSQL clock, so it is immune to host clock skew. Percentiles are across
individual transactions, never averaged windows.

**Gate: mean round trip < 200 ms AND completion ≥ 99.9 %.**

```bash
cd tazama-stress/items
HOT_ACCOUNTS=50 RATES="84 96 108" DUR=45 DRAIN=60 \
  bash _lib/sweep.sh item-NN-your-change "label"
# writes evidence/, metrics.json, REPORT.md and report.html automatically
node _lib/dashboard.js . item-NN-your-change > /tmp/dash.html   # whole-programme charts
```

**Certify before quoting anything:**

```bash
for run in 1 2 3; do
  HOT_ACCOUNTS=50 RATES="84 96" DUR=45 DRAIN=60 \
    bash _lib/sweep.sh item-NN/run$run "cert run $run"
done   # take the WORST case
```

`HOT_ACCOUNTS=50` is **mandatory** — without it the generator mints a fresh account per
transaction, per-account history stays at ~1 row, and the dominant cost vanishes. This one
flag changes the answer by ~30× and it hid the real bottleneck for 12 items.

The driver (`loadgen/rate-driver.js`) is **open-loop** — a fixed arrival schedule regardless
of response timing. A closed-loop driver can only ever push the system into overload.

### The instruments, and what each is blind to

| tool | what it answers |
|---|---|
| `_lib/sweep.sh` | the whole measurement: load, evidence, analysis, reports |
| `_lib/cpu-snapshot.sh` | **CPU-ms per container per transaction**, from cgroup counters differenced across the load window. Not `docker stats` — that costs 1–2 s of the SUT's own CPU per sample and returns an instantaneous rate |
| `evidence/rules_R<rate>.csv` | per-rule `prcgTm`, unnesting every typology (not `[0]`) and de-duplicated |
| `_lib/report-md.js` | `REPORT.md` per item: mermaid chart, per-service bars, per-rule bars, unattributed-time check |
| `_lib/dashboard.js` | whole-programme HTML: throughput per item, dataset volume, per-service CPU, changelog timeline |
| `_lib/pg-poolmax.sh` / `rule-pg-autoname.sh` | `status`/`on`/`off` for the two shims |
| `_lib/fill-history.sh` | rebuild dataset volume by driving real load |
| `_lib/restore-and-verify.sh` | post-fill: strip shims, settle, verify, warm pass |

> **`cpu_ms_per_txn` found the TP win and could never have found the pool win.** Connection
> exhaustion has no CPU signature at all, and it was worth more than every CPU change
> combined. Keep both lenses.

---

## 7. Traps that will bite you

1. **A cold container costs about one run of signal.** After every deploy, run 1 reads
   *worse* than baseline and run 2 shows the truth. This nearly caused a genuine win (TP) to
   be reverted. Always discard the first run after a recreate, or anchor with a rate you
   have measured before.
2. **Anchor every sweep with a known rate.** After a Postgres restart the buffer cache is
   cold; the 48 stage read 70.2 ms against a known 45.0 and that is the only reason the run
   was correctly thrown away.
3. **`too_many_clients` in `evidence/errors.txt` uses a 45-minute log window**, so it
   catches errors from *previous* runs. Always confirm with
   `docker logs --since 10m <ctr> | grep -ic "too many clients"` before believing it.
4. **Data volume and *shape* both matter.** Session 3 rebuilt history with random accounts
   and produced 566 k account/account_holder rows against ~191 k in the item-27 era, at the
   same transaction count. Three times the account cardinality is a harder dataset — the
   old 84 was not reproducible on it. Compare only across similar
   `pacs002_rows_before`, and re-certify at the current volume before quoting.
5. **Near the knee the system is bimodal.** 30 s samples locate a knee; they cannot certify
   a rate. This is what moved the answer from 60 to 48 in session 2, and it is why 96 failed
   then and passes now.
6. **`env_file` changes need `docker compose up -d` (recreate)**, not `docker restart` —
   restart reuses the baked-in environment and silently changes nothing. Use
   `_lib/apply-env.sh`. But note recreate **wipes the shims** (§4).
7. **After recreating NATS, wait ~60 s** for all 44 services to re-subscribe.
8. **After recreating Valkey the cache is cold** and the next sweep is not comparable.
9. **Verify every index with `pg_stat_user_indexes`.** Two indexes added on sound-looking
   reasoning turned out to have 1 and 0 scans.
10. **Timing tails above 4 294.967 ms are truncated** — every `prcgTm` is a proto `uint32`
    in nanoseconds. `4294967295` is a "never measured" sentinel.
11. **Changes from outside this exercise corrupt attribution.** Session 3 found all 33 rule
    containers still carrying item-28's shim, invisible to `docker inspect`, which would
    have silently contaminated the baseline. Hence the `status` commands in §4.
12. **`percentile_cont` returns double precision** and `round(double, int)` does not exist
    in Postgres. This silently produced empty per-rule evidence files. Cast to `::numeric`.

---

## 8. What to do next, in evidence order

### #1 — Absorb the fan-in burst, THEN re-try prepared statements

**Prepared statements were measured in session 3 and reverted — but they are the right fix
in the wrong order.** `items/item-40-prepared-stmts/` has the detail. Every component
improved: Postgres CPU-ms/txn 41.69 → 23.90 at 84 txn/s (−43 %), Σ33 rules' `prcgTm`
154.2 → 124.8 ms, 32 of 33 rules faster, core run queue at 108 txn/s **18 → 1**, and
108 txn/s went 5431 → **802 ms**. It is the only change that materially improves 108.

End-to-end latency still got worse (84: 52.9 → 121.4 ms; 96: 114.3 → 145.5 ms), because
**TP's CPU stayed flat at ~30 ms/txn while its stage time quadrupled, 6.7 → 25.6 ms p95.**
Flat CPU with quadrupled stage time is queueing, not work: rules finishing 19 % sooner
deliver all 34 results to the typology processor in a tighter burst, and TP is the
bottleneck service with the least slack to absorb it. Speeding up the fan-out concentrated
the fan-in.

So the ordering is: give the fan-in room first, then re-apply
`_lib/rule-pg-autoname.sh on`. Candidates, in rough order of cheapness:

- **TP worker capacity** — `MAX_CPU` above 8. Note an env change requires a recreate, which
  **wipes both shims** (§4); re-apply and re-verify after.
- **The Valkey serialisation point** — TP issues 35 `SADD`+`SCARD` per transaction against
  a single-threaded Valkey. Under a concentrated burst that is a plausible queue, and it is
  measurable directly with `valkey-cli CONFIG RESETSTAT` + `INFO commandstats`.
- **TP's residual ~30 CPU-ms/txn** — see #3.

If prepared statements are eventually kept, do them properly upstream: a `name:` on each
rule's query object, as the deployed `rule-011` fork already does. Two rules need care —
`rule-008` mutates `query.text` with a conditional `LIMIT`, `rule-078` switches text on
`process.env.QUOTING`. Each needs two names, or a fixed choice at startup.

### #2 — Publish `frms-coe-lib` and rebuild (makes the ceiling durable)

The pool bound is currently a shim one recreate away from vanishing. `64c048f` is ready.
This is maintenance, not discovery, and it protects the largest win on the rig.

### #3 — The typology processor's residual ~24–38 CPU-ms/txn

TP is still the largest consumer on `core` after the SCARD fix. It is invoked **35 times per
transaction** and `ruleResultAggregation` now runs only ~2 of those, so the residual is
dominated by *receiving* each message — the full transaction plus the network map decoded
fresh every time, ~94 KB of protobuf per transaction.

> **Do not repeat my mistake here.** I sized the fan-in as "45.55 ÷ 595 decodes" and
> concluded decoding was the whole cost. Removing 90 % of the decodes recovered 28 %, not
> the bulk. **Measure the split before designing the fix** — the cheap way is to instrument
> or A/B a payload change, not to divide one number by another.

### #4 — NATS is single-threaded and at 60 % of one core at 96 txn/s

`MAX_CPU` does not apply to it. It has been quietly rising with rate (55 % → 60 % → 60 %)
and is a hard single-core ceiling somewhere above 108 txn/s.

### #5 — Graceful degradation past the knee

At 108 the system stays lossless, but at 72 with unbounded pools it dropped 31 verdicts
rather than queueing. The pool bound removed that specific cause; whether the system now
degrades gracefully at *its* new knee is untested. Worth an item of its own — losing
verdicts silently is worse than being slow.

### #6 — Lower value

- **Fewer rules per typology** — largest effect available, quadratic in rule count, but a
  business decision.
- **PgBouncer** — sequence *after* #1, because transaction-mode pooling breaks named
  prepared statements. Much less attractive now that pools are bounded.
- Normalise `credttm` (24- vs 25-char formats mean text order ≠ chronological order, so the
  28 rules casting `CreDtTm::timestamptz` cannot simply drop the cast).

---

## 9. The diagnostic pattern that keeps working

> **High latency + every stage small + nothing saturated ⇒ the cost is somewhere your
> instrumentation is not pointing.**

It found the APM agent in session 1 (round trip 971 ms, stages summing to 212 ms, nothing
saturated → 35 ms once APM was off). It found the connection pool in session 3 (3132 ms at
72 txn/s, host 69.8 % busy, run queue 1, nothing near its cap).

The complementary one: **when one stage dominates, check whether the query is scanning.**
That is how rule-007 at 1942 ms turned out to be a JSONB-path full scan of a 192 k-row table.

And two more from session 3:

**A per-transaction cost that grows with rate is contention, not work.** Postgres going
41.7 → 76.4 CPU-ms/txn from 84 to 108 txn/s is what put prepared statements top of the list
— correctly; naming the statements removed it.

**Flat CPU with a growing stage time is queueing, and CPU accounting cannot see it.**
`cpu_ms_per_txn` fell across the board in item-40 while the metric got worse. It found the
TP fan-in win and was blind to both the connection pool and this. Always read the stage
timings beside it.
