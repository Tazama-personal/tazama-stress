# Deployment plan — six machines, service by service

Written 2026-08-06 against the measured audit in `AUDIT.md`, not against hostnames
or the provisioning intent (both were misleading). Every placement below cites the
measurement that drove it.

---

## 1. Machine allocation


| host      | cores / RAM | role                                                      | the measurement that put it here                                                                                                                                                                                 |
| --------- | ----------- | --------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **`.20`** | 26c / 42 GB | pipeline stack A,`TP x N`                                 | most cores, most RAM, best memory bandwidth (1665), no swap. Also**worst-connected** (1.1–2.1 ms RTT, highest jitter), so it must hold whole pipelines and never a shared tier.                                 |
| **`.16`** | 25c / 30 GB | pipeline stack B,`TP x N`                                 | 25 real cores. Explicitly**not** the database despite being named `tazama-db`: worst commit latency in the rig (1842 ops/s @ 543 µs) and worst memory behaviour under load (aggregate *falls* past n=8).        |
| **`.32`** | 16c / 32 GB | `raw_history` DB + PgBouncer + pipeline stack C (phase 3) | **best disk in the rig** (4796 fdatasync ops/s @ 208 µs, 657 MB/s seq) and 32 GB for page cache. Gets the read-hot database.                                                                                    |
| **`.38`** | 8c / 7.6 GB | `event_history` + `evaluation` DB + PgBouncer             | commit latency within 0.7 % of`.32` (4765 ops/s @ 210 µs) while being the **worst** stack host (memory bandwidth 890, collapsing to 844; 7.6 GB RAM). Its weaknesses are the ones Postgres does not care about. |
| **`.41`** | 6c / 7.6 GB | load generator                                            | never generate load on a host under test (item-18). Already the loadgen host.                                                                                                                                    |
| **`.30`** | 4c / 7.6 GB | image registry + second load generator                    | 4 cores cannot hold a 6.92-core stack, so it cannot be a pipeline host under any topology. A registry is idle during measurement, so it costs nothing here.                                                      |

`configuration` (8 MB, 31 typologies) goes on `.38` beside `event_history`. It is
read-mostly and every service caches it in-process for 300 s
(`LOCAL_CACHE_ENABLED=true`, `LOCAL_CACHETTL=300`), so its placement is immaterial.

## 2. Per-machine service list

### `.20` — pipeline stack A

```
tms, ed, tp x N, tadp, ef, rule-001..rule-091 (33), nats, valkey
```

### `.16` — pipeline stack B

```
tms, ed, tp x N, tadp, ef, rule-001..rule-091 (33), nats, valkey
```

Each stack is complete and self-contained. **NATS and Valkey are per-stack, never
shared** — a shared NATS puts the rule fan-out across hosts and recreates item-09;
a shared Valkey moves 269 commands per transaction onto the network.

### `.32` — read-hot database

```
postgres  (raw_history)          pgbouncer (transaction mode)
```

### `.38` — write database + config + registry trust already present

```
postgres  (event_history, evaluation, configuration)
pgbouncer (transaction mode)
```

### `.30` — registry and second generator

```
registry:2  (10.10.80.30:5000)   loadgen (secondary)
```

### `.41` — primary generator

```
loadgen (rate-driver.js), metrics collection
```

## 3. The one proposal I am not building as stated, and why

**"Give typology-processor its own machine."** The instinct is right — TP *is* the
largest single consumer at 34.9 % of stack CPU, 241 % of one core. But moving it to
its own host is the exact change that was measured twice on this rig and reverted
both times (item-set-001 item-16, item-set-002 item-09):


|                | before   | after         |
| -------------- | -------- | ------------- |
| p99 @ 24 txn/s | 161.6 ms | 205.7 ms      |
| p99 @ 30 txn/s | 225.9 ms | **1191.9 ms** |

The mechanism is specific and it applies *more* strongly to TP than to the rule
tier that was actually tested. **TP is the fan-in point**: all 34 rule results per
transaction converge on it. A transaction completes only when the slowest of those
34 arrives, so its latency is the **maximum of 34 draws**, not the mean. Adding
0.4–2.1 ms of cross-host RTT (with up to 0.96 ms jitter — measured, §6 of AUDIT.md)
to 34 messages does not add ~1 ms to the transaction; it shifts the maximum of 34
samples, and under load the queueing on that hop compounds instead of averaging.
That is why freeing 43 % of rule CPU bought nothing and cost 5x the p99.

`.20`, the natural candidate for a dedicated TP host, is also the **worst-connected
host in the rig**. Dedicating it to the fan-in point is the worst available pairing.

### What replaces it — TP replicas inside the local stack

Scale TP the way the platform already supports, with no hop and no code change:

**`frms-coe-startup-lib/src/services/natsService.ts:59`**

```js
subs.push(this.NatsConn.subscribe(consumerStream, { queue: this.functionName }));
```

Every service subscribes in a **NATS queue group** named after `FUNCTION_NAME`
(TP's is `typology-processor`). NATS delivers each message to exactly one member of
a queue group, so `N` TP containers on the same host load-balance the rule-result
stream automatically. `docker compose up -d --scale tp=N`, nothing else.

**This is race-free by construction**, which is the part that has to be right.
TP's fan-in state lives in Valkey, not in TP memory, and the accumulate-and-read is
a single atomic MULTI — **`frms-coe-lib/src/services/redis.ts:203`**:

```js
await this._redisClient.multi().sadd(key, valueBuffer).smembersBuffer(key).exec();
```

Exactly one replica's `SADD` takes the set to its 34th member, and that same
replica's `SMEMBERS` — inside the same MULTI — is the only one that observes all
34. Every other replica sees a short set and skips. TADProc's fan-in is the same
shape (`redis.ts:231`, `multi().sadd().scard()`).

TP also already runs internal workers (`MAX_CPU=8` in `tp.env`) and is using only
2.4 cores of that budget at the ceiling, so there are two independent knobs.

**This is also the highest-value untested experiment on the rig.** The per-host
ceiling of 26 txn/s was attributed to "queueing in the fan-out" at 52 % host
utilisation, with no service above 32 % of its assigned CPU. If TP is where that
queue forms, replicas raise the per-host ceiling and every later number moves. If
they do not, the queue is in NATS or the rule tier and we have located it by
elimination. Either outcome is worth more than any placement change.

## 4. Splitting the databases — building this as proposed

Natively supported, **zero code change**. Every database already has its own host
and port:

```
RAW_HISTORY_DATABASE_HOST     / _PORT
EVENT_HISTORY_DATABASE_HOST   / _PORT
EVALUATION_DATABASE_HOST      / _PORT
CONFIGURATION_DATABASE_HOST   / _PORT
```


| database                                       | host      | size at 568 k txns | write rate  | read profile                                                                |
| ---------------------------------------------- | --------- | ------------------ | ----------- | --------------------------------------------------------------------------- |
| `raw_history` (pacs008, pacs002)               | **`.32`** | 2.3 GB             | 2 rows/txn  | **all 33 rules read it** — the hot one, and `.32` has 32 GB for page cache |
| `event_history` (transaction, account, entity) | **`.38`** | 1.9 GB             | ~4 rows/txn | rules read account history                                                  |
| `evaluation` (verdicts)                        | **`.38`** | 1.3 GB             | 1 row/txn   | write-only, never on the critical read path                                 |
| `configuration`                                | **`.38`** | 8 MB               | none        | cached in-process, 300 s TTL                                                |

Why this is a real gain and not just rearrangement: **the database bottleneck here
is fsync, not CPU.** At 26 txn/s the whole platform used ~13 ms of database time
per transaction — 8 % of p99 — on a host at 13.8 % busy. What it will run out of is
commit capacity and connections. Splitting across two hosts doubles available
fdatasync capacity and halves connections per host.

**PgBouncer is a prerequisite either way.** 5 stacks x ~420 connections is ~2100.
Split over two hosts that is ~1050 each, still far past `max_connections = 600`, and
both escape routes are already closed by measurement: raising `max_connections` to
1000 cost ~50 % latency at every rate (item-36), and raising the per-pool bound to
12 brought back exhaustion — 211 `too_many_clients`, 134 lost verdicts (item-14).

Transaction pooling is incompatible with named prepared statements, so the shim
goes off (`_lib/rule-pg-autoname.sh off`). That costs nothing measurable: prepared
statements cut Postgres CPU 43 % and moved latency **not at all**.

`.38` holds three databases in 7.6 GB of RAM. That is the one number to watch —
`shared_buffers` stays modest (~1.5 GB) and PgBouncer keeps the backend count low.

## 5. Build and deploy from Tazama-personal

### Branch

`feat/perf-multihost` on the **Tazama-personal** org, in the repos that need it.

### Only two images need building

The three `frms-coe-lib` commits split cleanly by consumer:


| commit                            | touches             | needed by                              |
| --------------------------------- | ------------------- | -------------------------------------- |
| `1af88c6` proto `typologyResults` | `Full.proto`        | TP, TADProc                            |
| `28865b3` eval-row identity       | `evaluationBuilder` | TADProc                                |
| `64c048f` bound the PG pool       | all four builders   | everyone —**superseded by PgBouncer** |

So: **rebuild TP and TADProc only.** The 33 rules, TMS, ED and EF run stock
`tazamaorg/*:3.0.0` from Docker Hub, with PgBouncer doing the job the pool bound
was doing. That replaces "publish the lib and rebuild 35 images" with two builds
and is the difference between a day and an hour.

### The build risk to resolve first

`frms-coe-lib` on the branch is `7.0.0-rc.0`; TP's `package.json` pins
`@tazama-lf/frms-coe-lib: 6.0.0`. Building TP against 7.0.0-rc.0 may hit breaking
API changes. Lower-risk path, and the default:

1. cherry-pick `1af88c6` and `28865b3` onto the **6.0.0** base
2. `npm pack` → `frms-coe-lib-6.0.1-perf.tgz`
3. `COPY` the tarball into the TP and TADProc build contexts and install it

This keeps the API surface at 6.0.0 and avoids publishing to GitHub Packages
entirely — the `@tazama-lf` scope maps to the upstream org, so publishing under
Tazama-personal would mean renaming the scope in every dependent `package.json`.

### Registry

`registry:2` on `.30:5000`. `.38` and `.16` already trust `10.10.80.38:5000` in
`daemon.json`; `.32` trusts `10.10.80.32:5000` and `localhost:5000`. So
`insecure-registries` needs `10.10.80.30:5000` added on all six, then
`systemctl restart docker`. Doing that while the hosts are empty costs nothing —
later it means restarting a live stack.

### `tms-service` is deliberately excluded

Its `feat/performance` branch holds two changes that were measured and reverted,
one of which made TMS 48 % worse. It stays on the stock image.

## 6. Order of work, and what each step proves

Each step ends in a number, and no step starts before the previous one is
attributable. Sysctl normalisation comes first because `.32` has a 256-deep SYN
backlog against `.16`'s 65535, and this system fails on queueing — comparing hosts
across a 256x backlog difference is not a like-for-like comparison.


| #  | step                                                                                                                                                         | proves / gate                                                                                                                                  |
| -- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| 0  | normalise`somaxconn`, `tcp_max_syn_backlog`, `nofile`, port range across all six; open firewalld ports on `.20`/`.32`/`.30`                                  | hosts are comparable                                                                                                                           |
| 1  | registry on`.30`; add `10.10.80.30:5000` to all six `daemon.json`; restart docker                                                                            | `docker pull` works from every host                                                                                                            |
| 2  | cherry-pick lib commits,`npm pack`, build TP + TADProc, push to registry                                                                                     | two images present and pullable                                                                                                                |
| 3  | Postgres on`.32` (`raw_history`) and `.38` (`event_history`, `evaluation`, `configuration`); restore `configuration.sql` (31 typologies, 283 rule-instances) | `admin-service` reads the network map; 31 typologies present                                                                                   |
| 4  | PgBouncer on both DB hosts, transaction mode; prepared-statement shim off                                                                                    | `SHOW POOLS` serves; no `too_many_clients`                                                                                                     |
| 5  | **stack A on `.20`, `tp=1`**; correctness check — 40 transactions, all with a verdict, 31 typologies each                                                   | **correctness before any performance number.** An earlier TP change looked like a 28 % win for hours while silently dropping half the verdicts |
| 6  | certify stack A alone at 26 txn/s, p99 < 200 ms, 90 s stages                                                                                                 | the baseline reproduces on new hardware and split databases.**If it does not, stop** — adding hosts cannot fix a broken replica               |
| 7  | sweep`tp = 1, 2, 3, 4` on stack A                                                                                                                            | **does TP scaling raise the per-host ceiling above 26?** The central experiment                                                                |
| 8  | stack B on`.16`, round-robin from `.41`                                                                                                                      | ~2x the per-host figure; confirms replication adds                                                                                             |
| 9  | stack C on`.32` beside `raw_history`, if headroom                                                                                                            | third increment, or the point where the shared DB becomes the limit                                                                            |
| 10 | re-certify at aggregate rate, 3 runs, worst quoted;`REPORT.md` + charts                                                                                      | the number                                                                                                                                     |

## 7. Expected ceiling

If TP replicas do not move the per-host ceiling, the topology is bounded by the
certified 26 txn/s per stack:


| stacks | hosts        | expected  |
| -----: | ------------ | --------- |
|      2 | `.20`, `.16` | ~52 txn/s |
|      3 | +`.32`       | ~78 txn/s |

If TP replicas *do* move it — which step 7 settles — every figure above scales with
it, and 100 txn/s comes into range on two hosts rather than needing five stacks.

Each stack host stays at or under the ~52 % utilisation where latency historically
collapsed:


| host  | stacks | cores at ceiling | % of host |
| ----- | -----: | ---------------: | --------: |
| `.20` |   1–2 |        6.9–13.8 |  27–53 % |
| `.16` |   1–2 |        6.9–13.8 |  28–55 % |
| `.32` |   0–1 |           0–6.9 |   0–43 % |

## 8. The gate, unchanged

**p99 round trip < 200 ms**, completion >= 99.9 %, 90-second stages, three runs with
the worst quoted. Max is reported everywhere but is not a gate: it varies 70 % run
to run where the mean varies 3 %, so a passing result could be manufactured by
shortening the test.
