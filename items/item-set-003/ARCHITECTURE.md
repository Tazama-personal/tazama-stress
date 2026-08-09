# Tazama deployment guide — six machines, as actually built

Current as of 2026-08-06, describing what is deployed and running, not a proposal.
Every port and container name below was read off the live hosts.

---

## 1. Machine roles at a glance

```
                          ┌──────────────────────────────┐
                          │  .41  jump   6c / 7.6 GB     │
                          │  LOAD GENERATOR              │
                          │  rate-driver.js (node 18)    │
                          │  /opt/tazama-loadgen         │
                          └──────────────┬───────────────┘
                                         │ HTTP POST pacs008 + pacs002
                                         │ to TMS :5000
                                         ▼
┌───────────────────────────────────────────────────────────────────────────┐
│  .20  core4    26c / 42 GB    PIPELINE STACK A   (42 containers)          │
│                                                                           │
│   tms :5000 ──▶ nats ──▶ ed ──▶ 33 rules ──▶ tp ──▶ tadp                  │
│                  ▲        │         │         │        │                  │
│                  └────────┴─────────┴─────────┘        │                  │
│                       all on LOCAL nats                │                  │
│   valkey (fan-in state, per-transaction)  ◀────────────┘                  │
│   admin-service :5100    ef    postgres(socat shim) :15432                 │
└──────────┬───────────────────────────────────────┬────────────────────────┘
           │ raw_history                           │ configuration
           │ reads+writes                          │ event_history
           │                                       │ evaluation
           ▼                                       ▼
┌──────────────────────────┐          ┌──────────────────────────────┐
│ .32 core  16c / 32 GB    │          │ .38 core3  8c / 7.6 GB       │
│ pgbouncer :6432          │          │ pgbouncer :6432              │
│ postgres  :15432         │          │ postgres  :15432             │
│   raw_history            │          │   configuration              │
│   (pacs002, pacs008,     │          │   event_history              │
│    pain001, pain013)     │          │   evaluation                 │
│ BEST DISK IN RIG         │          │ 3 DBs, 1.5 GB shared_buffers │
└──────────────────────────┘          └──────────────────────────────┘

┌──────────────────────────┐          ┌──────────────────────────────┐
│ .30 core2  4c / 7.6 GB   │          │ .16 core5  25c / 30 GB       │
│ registry:2 :5000         │          │ RESERVED — stack B           │
│ (images for all hosts)   │          │ images pre-pulled, idle      │
│ secondary load generator │          │                              │
└──────────────────────────┘          └──────────────────────────────┘
```

## 2. Service inventory, machine by machine

### `.20` core4 — pipeline stack A, 42 containers

| container | image | published | role |
|---|---|---|---|
| `tazama-tms-1` | `tazamaorg/tms-service:3.0.0` | **5000**→3000 | ingest API; writes raw_history + event_history |
| `tazama-ed-1` | `tazamaorg/event-director:3.0.0` | — | reads network map, fans out to 33 rules |
| `tazama-tp-1` | **`10.10.80.30:5000/typology-processor:perf-multihost`** | — | fan-IN; scores typologies |
| `tazama-tadp-1` | **`10.10.80.30:5000/event-adjudicator:perf-multihost`** | — | aggregates typologies, writes the verdict |
| `tazama-ef-1` | `tazamaorg/event-flow:3.0.0` | — | event-flow rule processor |
| `tazama-rule-XXX-1` ×33 | `tazamaorg/rule-XXX:3.0.0` | — | one container per rule |
| `tazama-nats-1` | `nats:2` | 14222→4222, 16222, 18222 | **local** message bus |
| `tazama-valkey-1` | `valkey/valkey:7.2.5` | 16379→6379 | **local** fan-in state + DataCache |
| `tazama-admin-service-1` | `tazamaorg/admin-service:3.0.0` | 5100→3100 | config admin API |
| `tazama-postgres-1` | `alpine/socat:latest` | 15432→5432 | shim only, see §6 |

Only TP and TADProc come from the private registry. Everything else is stock
Docker Hub — see §7 for why that is deliberate.

### `.32` core — read-hot database
| container | published | contents |
|---|---|---|
| `tazamadb-postgres-1` | 15432→5432 | `raw_history`: pacs002, pacs008, pain001, pain013 |
| `tazamadb-pgbouncer-1` | **6432** | transaction-mode pool in front of the above |

### `.38` core3 — config + write databases
| container | published | contents |
|---|---|---|
| `tazamadb-postgres-1` | 15432→5432 | `configuration`, `event_history`, `evaluation` |
| `tazamadb-pgbouncer-1` | **6432** | transaction-mode pool, three separate server pools |

### `.30` core2 — registry
| container | published | contents |
|---|---|---|
| `registry` | **5000** | `typology-processor:perf-multihost`, `event-adjudicator:perf-multihost` |

Every host has `10.10.80.30:5000` in `insecure-registries`.

### `.41` jump — load generator
No containers. `/opt/tazama-loadgen`, node 18, driven from the workstation over ssh.

### `.16` core5 — reserved for stack B
Idle, images pre-pulled so it deploys in minutes.

## 3. How one transaction flows

```
loadgen (.41)
  │  POST /execute  pacs008   ──▶ tms :5000  (.20)
  │  POST /execute  pacs002   ──▶ tms :5000  (.20)
  ▼
tms ──── writes ────▶ raw_history.pacs008/pacs002      (.32:6432)  ingest_at stamped here
    └─── writes ────▶ event_history.transaction/...    (.38:6432)
    └─── publishes ─▶ NATS subject "event-director"    (local)
  ▼
ed  ─── reads network map ──▶ configuration            (.38:6432, cached 300 s in-process)
    └── publishes ─▶ 33 rule subjects                  (local NATS)
  ▼
33 rules IN PARALLEL ── each reads ──▶ raw_history     (.32:6432)
                                      event_history    (.38:6432)
                                      configuration    (.38:6432)
         └── each publishes ─▶ "pub-rule-XXX@1.0.0"    (local NATS)
  ▼
tp  ── subscribes to all 34 pub-rule subjects
    ── per rule result: MULTI[SADD, SMEMBERS] on valkey (local)   ◀── THE FAN-IN
    ── when a typology's rules are all present, scores it
    └── publishes ONE message with typologyResults[]  ─▶ "typology-<cfg>"
  ▼
tadp ── MULTI[SADD, SCARD] on valkey (local)
     ── when all 31 typologies present, writes the verdict
     └── writes ─▶ evaluation.evaluation              (.38:6432)  written_at stamped here
```

**Round-trip latency = `evaluation.written_at` (.38) − `raw_history.pacs002.ingest_at` (.32).**
Differenced across two hosts, which is only valid because every clock in the rig is
within 1 ms of its NTP source (verified before every sweep; the sweep aborts above
10 ms).

**85 NATS messages per transaction**, of which the fan-out is 68 (34 out to rules,
34 back to TP). All of them stay on the local bus — see §5.

## 4. Database routing — which service uses which database

| service | configuration | event_history | raw_history | evaluation |
|---|---|---|---|---|
| tms | — | write | **write** | — |
| ed | read | — | — | — |
| 33 rules | read | **read** | **read** | — |
| tp | read | — | — | — |
| tadp | read | — | read | **write** |
| ef | read | — | — | — |
| admin-service | read/write | read | — | read |

Host mapping, set per service via env vars:
```
CONFIGURATION_DATABASE_HOST=10.10.80.38   PORT=6432
EVENT_HISTORY_DATABASE_HOST=10.10.80.38   PORT=6432
EVALUATION_DATABASE_HOST=10.10.80.38      PORT=6432
RAW_HISTORY_DATABASE_HOST=10.10.80.32     PORT=6432
```
Nothing connects to Postgres directly; port 6432 is always PgBouncer.

## 5. Two rules that govern the whole layout

**NATS and Valkey are per-stack and never shared.** A transaction completes only when
the *slowest of 34* parallel rules answers, so its latency is the maximum of 34 draws,
not the mean. Putting the fan-out across hosts was measured twice and reverted both
times: p99 at 30 txn/s went 225.9 ms → **1191.9 ms**. A shared Valkey would likewise
move 269 commands per transaction onto the network.

**The databases are the one deliberate exception**, because a database call is a
single synchronous request/response on the critical path — not multiplied by 34 — and
splitting them buys real commit capacity. `.32` gets the read-hot `raw_history`
because all 33 rules query it and `.32` has both the best measured disk in the rig
(4796 fdatasync ops/s @ 208 µs) and 32 GB for page cache.

## 6. Things that look wrong but are correct

**`tazama-postgres-1` on `.20` is a socat shim, not a database.** It exists only to
satisfy `depends_on: postgres` in the upstream compose files. No service routes
database traffic through it; every service reaches its own database host directly via
the env vars in §4. It forwards to `.38:6432` so anything resolving the bare hostname
`postgres` still lands somewhere real.

**Only 2 of 42 images come from the registry.** The three `frms-coe-lib` changes split
by consumer: the batched `typologyResults` proto field is needed by TP and TADProc, the
evaluation-row identity change by TADProc, and the bounded Postgres pool by everything
— but **PgBouncer does the pool's job at the proxy**, so the 33 rules, TMS, ED and EF
run stock. That turned "publish the lib and rebuild 35 images" into two builds.

**PgBouncer is mandatory, not an optimisation.** The 33 rules run the stock lib whose
builders take node-postgres's default of 10 connections per pool, three pools each —
about **990 client connections per stack** against `max_connections` 600. Both direct
escapes are closed by measurement: `max_connections=1000` cost ~50 % latency at every
rate, and a per-pool bound of 12 produced 211 `too_many_clients` and 134 lost verdicts.
Transaction pooling multiplexes ~990 clients onto a few dozen server connections.

**Prepared statements are off.** They are incompatible with transaction pooling, and
were measured as worth 43 % of Postgres CPU but **zero** latency.

## 7. Operating it

### Deploy a stack on a host
```bash
HOST=core4 TP=1 bash items/_lib/deploy-stack.sh          # stack A
HOST=core5 TP=1 PROJ=tazama bash items/_lib/deploy-stack.sh   # stack B on .16
```
Ships the compose set, rewrites every env file to the split databases, pulls the two
registry images, brings up 42 containers, waits 60 s for NATS subscription, reports
container and error counts.

### Scale typology-processor within a stack
```bash
cd /opt/tazama-stack && docker compose -p tazama <compose flags> up -d --scale tp=3
```
Works with no code change because every service subscribes in a **NATS queue group**
named after `FUNCTION_NAME` (`frms-coe-startup-lib/src/services/natsService.ts:59`), so
NATS delivers each rule result to exactly one replica. Race-free because the fan-in
state lives in Valkey behind a single atomic MULTI
(`frms-coe-lib/src/services/redis.ts:203`): exactly one replica's `SADD` completes the
34-member set, and only that replica observes all 34.

### Databases
```bash
cd /opt/tazama-db && docker compose -p tazamadb -f db-32-raw_history.yml up -d        # .32
cd /opt/tazama-db && docker compose -p tazamadb -f db-38-config-event-eval.yml up -d  # .38
```
Schema comes from `deploy/init-*.sql`; the measurement columns and tuning indexes from
`deploy/02-instrumentation*.sql` — **these are not optional**, `written_at` and
`ingest_at` *are* the metric.

### Measure
```bash
STACKS="core4" RATES="10 18 26 34 42" bash items/_lib/sweep-mh.sh <item-dir> "label"
STACKS="core4 core5" RATES="20 40 60" bash items/_lib/sweep-mh.sh <item-dir> "label"
```
Checks every clock first and aborts above 10 ms skew; flushes Valkey so the leak
metric means something; runs one driver per stack at rate/N on disjoint payload
windows so no EndToEndId is ever sent twice; collects `ingest_at` from `.32`,
`written_at` from `.38`, per-rule `prcgTm`, cgroup CPU/memory from every host, and
reports p99 **per stack as well as aggregate**.

### Rebuild the history dataset
```bash
TARGET=568000 RATE=120 bash items/_lib/fill-history-mh.sh
```
Stops the rule tier first (with 33 rules running the pipeline absorbs ~40 txn/s while
ingest accepts 250+, so backlog compounds), drives real load so every generated column
and foreign key is consistent by construction, restarts the rules and waits 90 s.

## 8. Health checks worth knowing

```bash
# stack
ssh core4 'docker ps -q | wc -l'                        # expect 42 + extra tp replicas
ssh core4 'docker ps --format "{{.Names}} {{.Status}}" | grep -v " Up "'   # expect empty

# the proto field that silently breaks everything if absent
ssh core4 'docker exec tazama-tp-1 /nodejs/bin/node -e "
 const fs=require(\"fs\"),p=require(\"path\");
 const r=require.resolve(\"@tazama-lf/frms-coe-lib/lib/helpers/protobuf\",
   {paths:[\"/home/app/node_modules/@tazama-lf/frms-coe-startup-lib/lib/services\"]});
 console.log(fs.readFileSync(p.join(p.dirname(r),\"proto\",\"Full.proto\"),\"utf8\")
   .includes(\"typologyResults\")?\"FIELD_OK\":\"MISSING\")"'

# connection pressure -- cl_waiting must be 0
ssh core  'docker exec tazamadb-pgbouncer-1 psql -h 127.0.0.1 -p 6432 -U postgres -d pgbouncer -Atc "show pools"'
ssh core3 'docker exec tazamadb-pgbouncer-1 psql -h 127.0.0.1 -p 6432 -U postgres -d pgbouncer -Atc "show pools"'

# dataset
ssh core  'docker exec tazamadb-postgres-1 psql -U postgres -d raw_history -Atc "select count(*) from pacs002"'
```

**`FIELD_OK` is the single most valuable check.** If it reads `MISSING`, protobuf
silently drops `typologyResults`, TADProc receives `undefined`, and the pipeline
ingests every transaction while writing **zero** verdicts — with no error at the
sender. That is exactly what happened on first deploy, caused by a nested
`frms-coe-lib` copy inside `frms-coe-startup-lib` that `require.resolve` preferred.

## 9. Capacity — what this hardware can and cannot do

**Available: 85 cores, 124 GB RAM, 1059 GB disk across six machines.** That is a lot,
and it is worth being precise about which of it can be turned into TPS.

Measured constraints, all from `AUDIT.md`:

| constraint | measurement | consequence |
|---|---|---|
| all vCPUs are real | ALU work holds flat per-worker to full core count; steal 0.000 by two methods | core counts can be trusted for CPU-bound work |
| **memory bandwidth saturates ~8 workers/host** | allocation-heavy work: 115→186→454 ms/worker at 1→8→26 on `.20` | TP is exactly this workload, so ~2 stacks/host, not 3–4 |
| per-stack ceiling is queueing, not CPU | 26 txn/s at **52 % host utilisation**, no service above 32 % of its CPU | more cores on one stack does nothing |
| latency is max-of-34, not mean | slowest rule averaged 3.7 ms with a max of 241.6 ms | one rule's 1-in-1000 stall is a transaction's 1-in-30 |

So the honest arithmetic: **~250 CPU-ms per transaction** at the ceiling means 100
txn/s needs ~25 cores of pipeline, which the rig has several times over. The binding
constraint is not cores — it is how much throughput one fan-out topology sustains
before its tail breaks the gate, multiplied by how many such topologies the hardware
holds.

Two levers, in the order they are being tested:

1. **TP replicas within a stack** (`--scale tp=N`). If the fan-in queue is at TP, one
   stack's ceiling rises directly and fewer stacks are needed for the same TPS. Cheap
   to test, no code change. **This is the highest-value unknown on the rig.**
2. **More stacks** — `.16` (25c) then `.32` (16c, alongside its database). Each adds
   roughly a per-stack ceiling's worth of throughput as long as the shared databases
   keep up, which is what `cl_waiting` and `pg_stat_statements` are watched for.

The one lever that is **not** available on this hardware is reducing typology count:
identical code and rules cost TP 24.8 CPU-ms/txn on a 1-typology map and 122.76 on the
production 31-typology map. That is the only change with a multiple in it, and it is a
business decision about detection coverage, not an engineering one.
