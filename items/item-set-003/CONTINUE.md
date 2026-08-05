# item-set-003 — open

Starts 2026-08-04. Read `../item-set-002/CONTINUE.md` first, then
`../item-set-001/CONTINUE.md`. Between them they hold every change that was kept,
every one that was reverted with its reason, and the measurement traps.

## Why this set exists

**More hardware.** Hosts now available: `.16 .20 .30 .32 .34 .38 .41`.
Item-set-002 ended at **26 txn/s certified** on a single 16-core host, having
exhausted the single-host levers, with this arithmetic on the table:

> 100 txn/s needs ~25 cores of work done inside a 200 ms budget. One 16-core host
> cannot do it, and latency breaks at 52 % utilisation anyway.

The new hosts make 100 txn/s reachable, but **not** by the route that already
failed twice.

## The architecture question this set has to answer

item-09 sharded the **rule tier** onto a second host and it was reverted: rule CPU
on core fell 43 %, the host freed up, and p99 went **161.6 -> 205.7 ms** at 24 txn/s
and **225.9 -> 1191.9 ms** at 30. Cause: every rule message paid two cross-host
NATS hops, and because a transaction completes only when the **slowest of 34**
rules answers, added per-message latency compounds through the fan-out instead of
averaging out.

**So splitting one pipeline across hosts makes latency worse.** The lesson is that
the fan-out must stay local.

The route that has not been tried is the opposite: **replicate the whole pipeline
per host and load-balance transactions between them.** Each transaction then stays
on one host end to end -- no cross-host hop on the critical path -- so per-host
latency is the 26 txn/s profile already certified, and throughput adds up.

| hosts | expected txn/s at today's per-host ceiling |
|---:|---|
| 1 | 26 (measured) |
| 4 | ~104 |
| 5 | ~130 |

That is the first credible path to 100 txn/s in this whole exercise, and it needs
proving rather than assuming.

## What has to be worked out, in order

1. **Reachability and inventory.** `.16 .20 .30 .38` were unreachable at the time
   of writing (the whole subnet was down, including hosts that had been working),
   so nothing is known about their cores, memory or whether Docker is present.
   Establish that first: `nproc`, `free -g`, `docker ps`.

2. **What is genuinely shared.** A full stack per host is only correct if the
   shared state is. Per host, decide for each:
   - **PostgreSQL** — rules read account history. If each host has its own database
     the histories diverge and the rules see different worlds. Almost certainly
     must stay shared on `.34`, which is 5 % busy and has headroom.
   - **Valkey** — interim fan-in state, keyed by transaction. Transaction-local, so
     per-host is fine and avoids a cross-host hop on 269 commands per transaction.
   - **NATS** — must be per-host, otherwise the fan-out crosses hosts and this
     becomes item-09 again.
   - **configuration DB** — read-mostly, cached in-process with a 300 s TTL, so
     shared is fine.

3. **How transactions are distributed.** TMS is the entry point. Either the load
   generator addresses hosts round-robin, or something in front distributes. For
   measurement, round-robin from the generator is enough and avoids introducing a
   proxy into the latency path.

4. **Measure per-host first.** Bring up one replica stack, certify it in isolation
   at 26 txn/s, and only then add hosts. If a replica does not reproduce 26 on its
   own, adding more will not help and the difference has to be found first.

5. **Then measure the sum**, and watch for the shared Postgres becoming the new
   constraint: at 26 txn/s one host drives ~13 ms of database time per
   transaction, so four hosts is ~52 ms/s of DB work -- still small, but it is the
   one component every replica shares.

## Deployed state inherited from item-set-002

| | |
|---|---|
| certified | **26 txn/s**, p99 154.8 ms, 100 % completion |
| TP image | `tazamaorg/typology-processor:3.0.0-batch` |
| TADProc image | `tazamaorg/event-adjudicator:3.0.0-batch` |
| TMS image | `tazamaorg/tms-service:3.0.0-optimized` |
| pg pool max | **4** per pool — in-container shim |
| prepared statements | on — in-container shim |
| protobuf `typologyResults` | patched into TP and TADProc containers |
| Valkey | `--save ''` — persisted in the compose file |
| `max_connections` | 600 |
| network map | 31 typologies, 283 rule-instances |
| dataset | ~490 k pacs008 rows |

**Three of those live only inside running containers** and are erased by
`docker compose up -d`: the pool bound, the prepared-statement shim and the
protobuf field. `frms-coe-lib` `feat/performance` contains all three properly and
is pushed. **Publishing it and rebuilding is a prerequisite for standing up new
hosts** — otherwise every replica starts without them and will not reproduce 26.

Verify before any sweep:
```bash
bash _lib/pg-poolmax.sh status        # expect patched=39
bash _lib/rule-pg-autoname.sh status  # expect patched=33
```

## Carried forward, unfinished

- **TP's O(R^2) fan-in.** 34 sequential `MULTI[SADD, SMEMBERS]` per transaction,
  595 protobuf decodes, 33 of 34 reads discarded. The O(1) design is written up in
  item-set-002 and was reverted only because it changes TP's intermediate
  behaviour and 13 tests assert the old semantics. Worth doing before scaling out,
  because it multiplies across every replica.
- **Unbounded-history rules** (054, 063, 021/027). Invisible on this dataset --
  0.6 ms over 25 rows -- and ~97 ms over 141 M rows on production-scale data. A
  `LIMIT` and a lower time bound. Needs a detection-semantics decision, not just a
  code change.
- **The 1 % spike class.** ~0.77 % of transactions exceed 200 ms at the certified
  rate, clustered in time rather than spread, which points at discrete stalls
  rather than load. Accepted for now by moving the gate to p99.

## The gate

**p99 round trip < 200 ms**, completion >= 99.9 %, 90-second stages.

Max was tried and abandoned: it varies 70 % run to run where the mean varies 3 %,
so a passing result could be manufactured by shortening the test. Max is still
reported everywhere, and `charts/scatter.png` plots every individual transaction
so spikes and baseline drift can be told apart by eye.
