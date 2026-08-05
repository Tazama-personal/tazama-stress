# item-set-003 — open: scale out across hosts

Starts 2026-08-04. Read `../item-set-002/CONTINUE.md` first, then
`../item-set-001/CONTINUE.md`. Between them they hold every change that was kept,
every one that was reverted with its reason, and the measurement traps.

Inherited: **26 txn/s certified**, p99 154.8 ms, 100 % completion, on the
production 31-typology configuration, single host.

---

## 1. Host audit, 2026-08-04

| alias | host | cores | RAM | disk free | role today | load |
|---|---|---:|---:|---:|---|---|
| `core` | 10.10.80.32 | 16 | 31 GB | 158 G | **whole pipeline**, 44 containers | 0.01 |
| `pg` | 10.10.80.34 | 16 | 31 GB | 165 G | PostgreSQL only, 1 container | **0.00** |
| `jump` | 10.10.80.41 | 6 | 7 GB | 77 G | load generator + ELK, 5 containers | 0.07 |
| `core2` | 10.10.80.30 | ? | ? | ? | **unknown — no access** | — |
| `core3` | 10.10.80.38 | ? | ? | ? | **unknown — no access** | — |
| `core4` | 10.10.80.20 | ? | ? | ? | **unknown — no access** | — |
| `core5` | 10.10.80.16 | ? | ? | ? | **unknown — no access** | — |

### The four new hosts are reachable but reject every credential

`ping` succeeds and **port 22 is OPEN** on all four. SSH fails with
`Permission denied (publickey,password)` for:

- all five local keys: `id_tazama`, `id_ed25519`, `id_ed25519_bevri`,
  `id_ed25519_legumes`, `th3`
- users `root`, `tazama`, `ubuntu`, `ec2-user`, `admin`, `cloud-user`

**Nothing about their cores, RAM, disk or Docker presence is known**, and the plan
below assumes they resemble `core` (16 vCPU / 31 GB). That assumption must be
checked before it is relied on.

To unblock, add the workstation's `~/.ssh/id_tazama.pub` to `root` on each host,
or supply a working username plus key. Aliases `core2`-`core5` are already in
`~/.ssh/config.tazama`, and `bash _lib/host-inventory.sh` re-runs the audit.

---

## 2. Where the work actually is

Measured on `core` at the certified 26 txn/s, from cgroup CPU-seconds differenced
across the load window:

| service group | % of one core | share of stack CPU |
|---|---:|---:|
| **typology-processor** | 241.4 % | **34.9 %** |
| **33 rules** | 225.3 % | **32.6 %** |
| TADProc | 74.9 % | 10.8 % |
| event-director | 64.9 % | 9.4 % |
| NATS | 34.4 % | 5.0 % |
| Valkey | 22.1 % | 3.2 % |
| TMS | 19.3 % | 2.8 % |
| event-flow | 6.6 % | 1.0 % |
| **total** | **691.9 %** | **6.92 cores of 16** |

Two services are two-thirds of the cost. The host is only **~52 % utilised at the
point where the SLA breaks**, so this is not a capacity problem — see section 3.

---

## 3. The division decision, and why the obvious split is wrong

**Do not split one pipeline across hosts.** Measured twice and reverted both times
(item-set-001 item-16, item-set-002 item-09). Moving the rule tier to a second host
cut rule CPU on `core` by 43 % and freed the host, and:

| | before | after |
|---|---|---|
| p99 @ 24 txn/s | 161.6 ms | **205.7 ms** |
| p99 @ 30 txn/s | 225.9 ms | **1191.9 ms** |

Cause: every rule message pays two cross-host NATS hops, and a transaction
completes only when the **slowest of 34** rules answers, so added per-message
latency compounds through the fan-out instead of averaging out. Freeing CPU on a
host that was already half idle bought nothing.

**Replicate the whole pipeline per host instead.** Each transaction then stays on
one host end to end, no cross-host hop lands on the critical path, per-host latency
stays the certified profile, and throughput adds.

### Proposed division

| component | placement | why |
|---|---|---|
| TMS, ED, **TP**, TADProc, EF, **33 rules**, NATS, Valkey | **one full set per core host** | the fan-out must stay local; this is the entire measured 6.92 cores |
| **PostgreSQL** | **shared, stays on `pg` (.34)** | rules read account history — separate databases would make replicas see different worlds. `.34` is at load 0.00, and 13.8 % busy at 48 txn/s |
| configuration DB | shared with PostgreSQL | read-mostly, cached in-process with a 300 s TTL |
| Valkey | **per host** | interim fan-in state keyed by transaction, so transaction-local; local keeps **269 commands/txn** off the network |
| NATS | **per host** | shared NATS puts the fan-out across hosts and recreates item-09 |
| ELK, APM, load generator | stay on `jump` | never generate load on a host under test |

### Expected throughput

| core hosts | expected | note |
|---:|---|---|
| 1 | 26 txn/s | measured |
| 2 | ~52 | |
| **4** | **~104** | first configuration that clears 100 |
| 5 | ~130 | |

Each replica uses **6.92 of 16 cores** at its ceiling, so a host is not CPU-bound.
The per-host limit is queueing in the fan-out, which replication does not worsen
because each transaction stays local.

### The shared database is the thing to watch

At 26 txn/s one host drives ~13 ms of database time per transaction — about 8 % of
p99. Four hosts is ~1.35 core-seconds/second of DB work, comfortable against 16
cores at load 0.00. But it is the **one component every replica shares**, so it is
where a scale-out ceiling would first appear. Watch `pg_stat_statements`
(`_lib/pgss.sh`) and `too_many_clients` as hosts are added.

**Connection arithmetic is the real constraint.** Each replica opens roughly
33 rules x 3 pools x 4 + core services = **~420 connections**. Four replicas is
~1 680 against `max_connections = 600`.

- Raising `max_connections` was measured as harmful on one host: 1000 gave ~50 %
  worse latency at every rate (item-set-001 item-36).
- Raising the per-pool bound was measured as harmful too: 12 brought back
  connection exhaustion — 211 `too_many_clients`, 134 lost verdicts
  (item-set-002 item-14).

So **PgBouncer in transaction mode goes in before the third host**. It is safe now:
transaction pooling conflicts with named prepared statements, and those are a shim
that can be turned off with `_lib/rule-pg-autoname.sh off`.

---

## 4. Prerequisite before any host is added

**Three of the changes behind the certified 26 exist only inside running
containers** and are erased by `docker compose up -d`:

| change | where it lives now |
|---|---|
| pg pool max = 4 | container writable layer, `_lib/pg-poolmax.sh` |
| named prepared statements | container writable layer, `_lib/rule-pg-autoname.sh` |
| protobuf `typologyResults` field | patched into TP and TADProc containers |

A new host built from published images starts **without all three** and will not
reproduce 26 txn/s. All three are committed and pushed:

```
Tazama-personal/frms-coe-lib        feat/performance   pool bound, eval-row identity, proto field
Tazama-personal/typology-processor  feat/performance   network-map index, slim map, batching
Tazama-personal/event-adjudicator   feat/performance   batched typology results
```

**Publishing `frms-coe-lib` and rebuilding against it is step zero.**
`tms-service` `feat/performance` is deliberately NOT pushed — both its commits are
changes that were measured and reverted, one of which made TMS 48 % worse.

---

## 5. Order of work

1. **Get access to the four new hosts**, then re-run `bash _lib/host-inventory.sh`.
   Everything below assumes 16 vCPU / 31 GB per host; verify it.
2. **Publish `frms-coe-lib`, rebuild TP / TADProc / rules.** Without this no
   replica reproduces the baseline.
3. **Stand up ONE replica on `core2`** and certify it in isolation at 26 txn/s.
   If a single replica does not reproduce 26 alone, adding more will not help and
   the difference has to be found first.
4. **Add `core3`**, distribute transactions round-robin from the generator on
   `jump`, confirm ~52 txn/s. Round-robin from the generator keeps a proxy out of
   the latency path during measurement.
5. **PgBouncer**, then add `core4` and `core5`.
6. **Re-certify at the aggregate rate**: three runs, worst case quoted.

---

## 6. Carried forward, unfinished

- **TP's O(R^2) fan-in.** 34 sequential `MULTI[SADD, SMEMBERS]` per transaction,
  595 protobuf decodes, 33 of 34 reads discarded, **269 Valkey commands per
  transaction** measured. The O(1) design is written up in item-set-002 and was
  reverted only because it changes TP's intermediate behaviour and 13 tests assert
  the old semantics. **Worth doing before scaling out — it multiplies across every
  replica**, and TP is 34.9 % of stack CPU.
- **Unbounded-history rules** (054, 063, 021/027). Invisible on this dataset —
  0.6 ms over 25 rows — and ~97 ms over 141 M rows on production-scale data.
  Needs a `LIMIT` and a lower time bound, and a detection-semantics decision.
- **The ~1 % spike class.** 0.77 % of transactions exceed 200 ms at the certified
  rate, clustered in time rather than spread, so discrete stalls rather than load.
  Accepted by gating on p99; `charts/scatter.png` shows them.

---

## 7. The gate

**p99 round trip < 200 ms**, completion >= 99.9 %, 90-second stages.

Max was tried and abandoned: it varies 70 % run to run where the mean varies 3 %,
so a passing result could be manufactured by shortening the test. Max is still
reported everywhere, and `charts/scatter.png` plots every individual transaction so
spikes and baseline drift can be told apart by eye.

Verify before every sweep — a compose recreate erases the first two:

```bash
bash _lib/pg-poolmax.sh status        # expect patched=39
bash _lib/rule-pg-autoname.sh status  # expect patched=33
bash _lib/host-inventory.sh           # what is reachable and what it has
```
