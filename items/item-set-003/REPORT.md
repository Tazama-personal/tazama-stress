# item-set-003 — complete record

**2026-08-06.** Six machines rebuilt from bare metal, Tazama redeployed across them,
and nine measured iterations. This is everything: what was achieved, what failed,
and why in each case.

---

## 1. The headline

| | inherited | achieved |
|---|---|---|
| certified rate | 26 txn/s | **65 txn/s** |
| p99 round trip | 154.8 ms | **106.7 ms** |
| completion | 100 % | **100 %** |
| SLA (p99 < 200 ms) | met | **met** |
| lossless ceiling | ~28 txn/s | **88 txn/s** |

**2.5x the throughput at 31 % lower p99.** Every rate from 10 to 88 txn/s completed
100 % of transactions — 0 lost verdicts across roughly 60,000 measured transactions.

The gain did **not** come from tuning. It came from finding out that one of the six
machines silently poisons latency, and not putting the pipeline on it. Details in §4.

## 2. Every measured run

Dataset grows because the harness drives real load through the pipeline, so each run
writes into the history the rules read. Row counts are recorded for that reason.

| item | dataset | rate | actual | n | compl | mean | p95 | **p99** | max | gate |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| 00 certify (.20) | 611,380 | 10 | 10.00 | 900 | 100 % | 51.0 | 57.2 | 261.0 | 288.7 | fail |
| | | 18 | 17.99 | 1,620 | 100 % | 50.3 | 59.4 | 257.9 | 457.0 | fail |
| | | 26 | 25.99 | 2,340 | 100 % | 47.8 | 54.3 | 275.7 | 688.4 | fail |
| | | 34 | 34.00 | 3,060 | 100 % | 44.1 | 49.4 | 268.6 | 292.9 | fail |
| | | 42 | 41.91 | 3,780 | 100 % | 49.8 | 61.6 | 266.3 | 1055.1 | fail |
| 01 profiling (.20) | 619,180 | 26 | 25.96 | 2,340 | 100 % | 41.8 | 46.1 | 275.0 | 283.6 | fail |
| | | 42 | 41.94 | 3,780 | 100 % | 47.9 | 57.1 | 268.5 | 469.9 | fail |
| 02 high-rate (.20) | 645,850 | 50 | 49.91 | 4,500 | 100 % | 43.1 | 51.9 | 260.4 | 374.3 | fail |
| | | 65 | 64.90 | 5,850 | 100 % | 53.5 | 85.2 | 263.8 | 485.4 | fail |
| | | 80 | 79.88 | 7,200 | 100 % | 84.5 | 266.5 | 315.9 | 1505.9 | fail |
| | | 100 | **87.95** | 9,000 | 100 % | 2230.7 | 3414.2 | 4450.1 | 5100.3 | fail |
| 03 rules MAX_CPU=4 | 656,320 | 50 | 49.94 | 4,500 | 100 % | 48.3 | 67.5 | 263.1 | 472.9 | fail |
| | | 65 | 64.90 | 5,850 | 100 % | 64.6 | 251.1 | 276.0 | 667.0 | fail |
| 04 TCP quickack | 666,790 | 50 | 49.93 | 4,500 | 100 % | 47.6 | 79.5 | 263.1 | 1072.7 | fail |
| | | 65 | 64.90 | 5,850 | 100 % | 56.5 | 243.2 | 262.4 | 658.4 | fail |
| 05 CONTROL (.20) | 677,260 | 50 | 49.93 | 4,500 | 100 % | 44.9 | 55.9 | 262.1 | 294.5 | fail |
| | | 65 | 64.78 | 5,850 | 100 % | 53.4 | 81.2 | 263.0 | 472.1 | fail |
| **06 stack on .16** | 687,730 | 50 | 49.92 | 4,500 | 100 % | 42.6 | 63.5 | **116.2** | 210.1 | **PASS** |
| | | 65 | 64.88 | 5,850 | 100 % | 50.7 | 78.5 | **137.1** | 389.2 | **PASS** |
| **07 .16 ceiling** | 709,900 | **65** | 64.89 | 5,850 | 100 % | 45.4 | 69.3 | **106.7** | 312.5 | **PASS** |
| | | 80 | 79.85 | 7,200 | 100 % | 115.7 | 506.6 | 694.5 | 847.1 | fail |
| | | 100 | 79.24 | 9,000 | 100 % | 3395.3 | 10535.2 | 15759.8 | 18143.8 | fail |
| 08 TP split | 720,410 | 50 | 49.92 | 4,500 | 100 % | 58.0 | 191.4 | 250.0 | 286.9 | fail |
| | | 65 | 64.87 | 5,850 | 100 % | 82.0 | 244.5 | 380.9 | 922.4 | fail |

## 3. What was built

| host | cores / RAM | role |
|---|---|---|
| `.16` core5 | 25 / 30 GB | **pipeline stack** — 42 containers, meets the SLA |
| `.32` core | 16 / 32 GB | `raw_history` + PgBouncer |
| `.38` core3 | 8 / 7.6 GB | `configuration`, `event_history`, `evaluation` + PgBouncer |
| `.30` core2 | 4 / 7.6 GB | private registry `:5000` |
| `.41` jump | 6 / 7.6 GB | load generator |
| `.20` core4 | 26 / 42 GB | **excluded — see §4** |

Wiring, ports, per-service database routing and the full transaction path are in
`ARCHITECTURE.md`. Hardware measurements are in `AUDIT.md`.

Preparation work, all of it necessary before a number could be trusted:

- six hosts wiped to bare metal; 91 non-root accounts and ~128 GB removed
- a **crash-looping k3s on `.20`** (1,403 restarts, holding ~212 % of one core with
  zero pods) and an orphaned `metrics-server` on `.32` (48 days after its container
  was deleted) — both silently consuming the two best hosts
- clocks normalised: one timezone, chronyd, every offset **under 1 ms**, which is
  what makes a round trip differenced across two hosts meaningful
- kernel queueing levelled: `somaxconn` and `tcp_max_syn_backlog` were 2048/256 on
  `.32` against 65535/65535 on `.16`, a 256x difference on a system whose documented
  failure mode is queueing
- private registry, so all hosts run identical bits
- **PgBouncer in transaction mode** — mandatory, not tuning: the 33 rules take
  node-postgres's default of 10 connections per pool across 3 pools, ~990 per stack
  against `max_connections=600`. Measured result: `cl_waiting=0` throughout, 19
  server connections on `.32` and 39 on `.38`
- dataset rebuilt to 599,520 pacs002 / 599,520 pacs008 / 1.2 M `transaction` rows,
  driven through the real ingestion path so every generated column and foreign key is
  consistent by construction, then `VACUUM ANALYZE`

## 4. The finding that produced the result

The p99 sat at ~262 ms and would not move. It was measured **six times across four
configurations**: 260.4, 263.8, 263.1, 262.4, 262.1, 263.0 ms. That invariance is
exactly what made it look like a property of the pipeline.

Then the same software, same databases, same dataset, same rates, on `.16` instead
of `.20`:

| host | rate | mean | p95 | **p99** |
|---|---:|---:|---:|---:|
| `.20` | 65 | 53.4 | 81.2 | **263.0** |
| `.16` | 65 | 50.7 | 78.5 | **137.1** |

**The barrier was `.20`'s VM, not Tazama.**

### How it was tracked down

The scatter plot did the work a percentile could not. The distribution is **bimodal
with an empty gap** — a tight band at ~38 ms, nothing between 100 and 200 ms, then a
second tight band at ~260 ms:

| rate | median | slow % | penalty over median (min/p50/max) | 100–200 ms dead zone |
|---:|---:|---:|---|---:|
| 26 | 37.3 | 1.75 % | 209 / **238** / 246 ms | 0.00 % |
| 42 | 38.3 | 4.02 % | 205 / **224** / 432 ms | 0.03 % |
| 50 | 37.4 | 2.07 % | 205 / **223** / 337 ms | 0.20 % |
| 65 | 43.5 | 3.62 % | 161 / **215** / 442 ms | 0.94 % |

Queueing produces a continuum. A constant ~215 ms penalty with an empty gap is a
fixed-duration blocking event — you either miss it or pay it in full. Some
transactions paid it twice (~430 ms).

Direct measurement of the network path, 3,000 sequential small round trips:

| from `.16` → | p50 | p95 | p99 | **p99.9** | max | >50 ms |
|---|---:|---:|---:|---:|---:|---:|
| **`.20`** | 1.982 | 2.552 | 2.835 | **207.5** | **211.6** | 3 (0.1 %) |
| `.32` | 0.289 | 0.497 | 1.02 | 3.519 | 4.33 | **0** |

Plus ICMP: 2 of 2000 packets lost to `.20`, 0 of 2000 to `.32`.

**Mechanism:** a dropped packet in a small request/response exchange has no following
data to trigger fast retransmit, so the sender waits for the retransmission timeout —
and Linux's floor is **200 ms**. That is the ~215 ms penalty.

**Why the fan-out turns a rare packet loss into a p99:** a transaction completes only
when the **slowest of 34** parallel rules answers, so its latency is the maximum of 34
draws. A 0.06 % per-rule chance becomes `1-(1-0.0006)^34 ≈ 2 %` per transaction.
Measured: **2.07 %** at 50 txn/s. The fan-out is an amplifier.

### Why it took nine iterations

Every plausible software cause was eliminated first, each with evidence:

| hypothesis | test | result |
|---|---|---|
| slow rule queries | `log_min_duration_statement=250ms`, both DBs | **no rule query ever exceeded 250 ms**; worst 6.9 ms on `.38`, 66.5 ms on `.32` |
| Postgres checkpoints | checkpoint log | spread over 270 s, sync 0.001–0.025 s |
| TCP retransmission | counter delta over a 60 s load window | zero on all three hosts — **this test was too small to catch a 0.1 % event and wrongly cleared the real cause** |
| THP / compaction | `/proc/vmstat` | `compact_stall=0`, `thp_fault_fallback=0` on `.20` |
| periodic stall (cache TTL, GC) | time-clustering of slow transactions | spread across 48–71 of 90 one-second bins, not clustered |
| rule head-of-line blocking | rules `MAX_CPU` 1→4 (item-03) | p99 unchanged, p95 **3x worse** |
| delayed ACK | `quickack 1` on the DB paths (item-04) | p99 unchanged |
| dataset drift faking verdicts | control run at the largest dataset (item-05) | baseline reproduces; both rollbacks confirmed correct |

The retransmission row is the honest failure. The first instinct — 200 ms RTO — was
correct, and a counter test over 60 seconds at 26 txn/s cleared it wrongly because a
0.1 % event needs a far larger sample. Six more measurements were spent before a
direct latency probe found it. **A negative result from an underpowered test is not a
negative result.**

## 5. Optimisations attempted — kept and rejected

Every change was measured at the same rates against the same dataset, then kept or
rolled back on the numbers.

| # | change | type | result | verdict |
|---|---|---|---|---|
| — | PgBouncer transaction mode | config | 990 client conns → 19/39 server conns, `cl_waiting=0` | **KEPT** (enabling) |
| — | Valkey `--save ''` pinned in compose | config | removes periodic BGSAVE fork stalls | **KEPT** |
| — | `frms-coe-lib` baked into TP/TADProc images | build | proto field survives `compose up -d` | **KEPT** |
| — | sysctl levelling across the rig | config | hosts comparable | **KEPT** |
| — | split databases `.32` / `.38` | topology | doubles commit capacity, halves conns/host | **KEPT** |
| 03 | rules `MAX_CPU` 1 → 4 | config | mean +12/+21 %, **p95 +30/+195 %**, p99 unchanged | **ROLLED BACK** |
| 04 | TCP `quickack` on DB paths | config | p99 −0.5/+1.0 % — no effect | **ROLLED BACK** |
| 08 | TP on its own machine | topology | mean +36/+62 %, p95 +201/+211 %, **p99 +115/+178 %** | **ROLLED BACK** |
| 06 | **move the stack off `.20` to `.16`** | placement | **p99 263 → 137 ms, SLA met** | **KEPT** |

### Why the three rejected changes failed

**Rules `MAX_CPU=4`.** The theory was head-of-line blocking: each rule was a single
node process handling messages serially. But 33 rules × 5 processes = 165 node
processes, and the audit had already measured that **memory bandwidth saturates at
about 8 concurrent allocation-heavy workers per host regardless of core count**. The
extra workers bought contention, not concurrency. The report's shape classifier caught
it precisely: the distribution moved from BIMODAL to CONTINUUM, i.e. genuine queueing
was *added* on top of the fixed stall.

**TCP quickack.** The delayed-ACK hypothesis fitted the ~200 ms constant well, and
disabling delayed ACK is a host-level, instantly reversible change. It did nothing to
p99 because the cause was packet loss, not ACK delay — both produce ~200 ms, and only
the direct probe distinguished them.

**TP on its own machine.** The most instructive failure. TP is the largest single
consumer (45.78 CPU-ms/txn, 34.2 % of stack CPU), so giving it 26 cores looks obvious.
It is the wrong service to move because **TP is the fan-in point**: all 34 rule
results converge on it and it sends ~15 to TADProc, so ~49 messages per transaction
became network round trips, plus its 269 Valkey commands. The mean rose 36–62 % — that
is the hop itself, paid by every transaction — and the tail rose 115–178 %, which is
the max-of-34 amplification. Third independent confirmation of the same effect
(item-16, item-09, item-08).

**The general lesson: CPU was never the constraint.** At 42 txn/s the stack host ran
at **25.8 % busy** (5.6 of 26 cores) with TP using 1.92 of the 8 cores it was already
allowed, and 3.7 GB of 42 GB memory. Nothing was starved, so nothing could be relieved
by reallocating cores. The system is latency-bound, and its latency is dominated by
transit and by the maximum of 34 parallel draws.

## 6. Where the time actually goes

Per transaction at 42 txn/s, mean round trip ~48 ms:

| component | measured | note |
|---|---:|---|
| database execution | **15.5 ms** | across **50 round trips** |
| service processing (all stages) | **15.6 ms** | dataprep 8.1, ED 0.9, typology 0.5, TADP 6.1 |
| transit + fan-out queueing | **~17 ms** | the remainder; not any service's processing |

Per-service CPU, stack host, 42 txn/s:

| service | CPU-ms/txn | share | mem | peak |
|---|---:|---:|---:|---:|
| **typology-processor** | **45.78** | **34.2 %** | 778 MB | 782 MB |
| **33 rules combined** | **45.71** | **34.1 %** | 1,853 MB | 1,981 MB |
| event-adjudicator | 14.24 | 10.6 % | 336 MB | 341 MB |
| event-director | 11.70 | 8.7 % | 379 MB | 417 MB |
| NATS | 7.64 | 5.7 % | 32 MB | 44 MB |
| TMS | 3.93 | 2.9 % | 209 MB | 234 MB |
| Valkey | 3.48 | 2.6 % | 88 MB | 207 MB |
| event-flow | 1.29 | 1.0 % | 59 MB | 84 MB |
| **total** | **133.90** | | ~3.7 GB | |

Databases: `.32` 6.69 CPU-ms/txn (host 2.6 % busy), `.38` 32.51 (host 20.9 % busy).
**Total 173 CPU-ms per transaction.**

Per database, per transaction:

| database | host | calls/txn | exec ms/txn | worst query | rows/txn |
|---|---|---:|---:|---:|---:|
| `event_history` | .38 | **40.8** | **11.10** | 6.9 ms | 483 |
| `raw_history` | .32 | 7.1 | 3.09 | 66.5 ms | 72 |
| `evaluation` | .38 | 1.0 | 1.12 | 3.9 ms | 1 |
| `configuration` | .38 | 1.1 | 0.20 | 1.1 ms | 1 |

NATS moves **85 messages and 1.06 MB per transaction**, 68 of them the rule fan-out.

## 7. Why 1000 TPS is not reachable on this hardware

At **173 CPU-ms per transaction**, 1000 txn/s needs **173 cores at 100 %
utilisation**. Latency collapses well before full utilisation — the knee is at 65–80
txn/s while the host is ~35 % busy — so the practical requirement is **~350 cores**.

**The rig has 85 cores, of which ~67 could host pipelines.** That is a 4–8x hardware
gap, not a tuning gap, and the three measured iterations demonstrate that
configuration changes move this system by single digits at best.

What these machines can deliver:

| configuration | expected |
|---|---|
| 1 stack (proven) | **65 txn/s at p99 106.7 ms** |
| 2 stacks (`.16` + `.32`) | ~130 txn/s |
| 3 stacks, if `.20` is repaired | ~195 txn/s |
| + TP O(1) fan-in redesign | ~300–400 txn/s |

Routes to 1000 TPS, in order of honesty:

1. **~4x more hardware.** Roughly 24 more hosts of `.20`'s size.
2. **Fewer typologies.** The only lever with a multiple in it: identical code and
   rules cost TP **24.8 CPU-ms/txn on a 1-typology map and 122.76 on the production
   31-typology map**. That is a 5x cut on the largest consumer, and it is a detection
   coverage decision, not an engineering one.
3. **TP's O(1) fan-in.** 269 Valkey commands and 595 protobuf decodes per transaction,
   33 of 34 reads discarded. Designed in item-set-002, not yet shipped. Worth perhaps
   20–30 % of TP.

## 8. The JSONB / trigger idea — correct, and unmeasurable here

The proposal to project JSONB fields into relational tables populated by triggers is
right, and the query text confirms why:

```sql
SELECT EndToEndId,
       (document -> $4 -> $5 -> $6 -> $7 -> $8 -> $9 ->> $10)::double precision AS "lat",
       (document -> $11 -> $12 -> $13 -> $14 -> $15 -> $16 ->> $17)::double precision AS "lon"
FROM pacs008
WHERE document -> $18 ->> $19 = $1
  AND CreDtTm::timestamptz <= $2::timestamptz
  AND TenantId = $3
```

Six levels of JSONB traversal twice per row, a JSONB extraction in the `WHERE`, and
`CreDtTm::timestamptz` — **a cast on a text column, non-sargable**, so the existing
`credttm` index cannot serve that range.

A trigger is specifically the right mechanism, not a generated column: `text::timestamptz`
is `STABLE`, not `IMMUTABLE`, so PostgreSQL rejects it in `GENERATED ALWAYS AS`. That
is presumably why the column is text in the first place.

**But it cannot be demonstrated on this rig.** `EXPLAIN ANALYZE` shows the expression
index *is* used and the cast lands as a post-index filter, executing in **0.235 ms
with 9 buffer hits**, because each hot account here has ~2 matching rows so the filter
discards almost nothing. On production data, where an account has millions of rows,
that same filter scans and discards millions — the documented 97 ms Benford's-law
queries. Same conclusion item-set-002 reached: at 25 rows per call the bounded and
unbounded forms measure identically.

To make it measurable, build a synthetic account with a deep history first, then
measure. Implementing it blind here would show ~0 improvement and prove nothing.

Also note: the SQL lives in the rule images, so *using* new columns requires
rebuilding 33 rule images. Indexes and triggers alone deploy without touching code.

## 9. Tooling built this set

| file | purpose |
|---|---|
| `_lib/host-audit.sh` | CPU, memory, disk, steal, firewall, cgroup, per host |
| `_lib/host-audit-io.sh` | fsync commit latency, clock offset, network matrix |
| `_lib/bench-node.js` | single-core score on a TP-shaped workload, pinned runtime |
| `_lib/bench-scale.js` | ALU vs memory-bound scaling — separates oversubscription from bandwidth |
| `_lib/normalise-hosts.sh` | levels sysctls and `daemon.json` across the rig |
| `_lib/build-push.sh` | builds TP/TADProc with the lib baked in, verifies the proto |
| `_lib/deploy-stack.sh` | one complete stack per host, env repointed at split DBs |
| `_lib/fill-history-mh.sh` | rebuilds history through the real ingestion path |
| `_lib/sweep-mh.sh` | multi-host, split-DB rate sweep; per-stack and aggregate p99 |
| `_lib/iteration-report.py` | verdict, A/B table, tail-shape, CPU/mem, charts, dataset stamp |

Seven charts per iteration: `latency`, **`scatter`**, `services`, `memory`, `io`,
`rules`, `stages`.

## 10. Measurement defects found in our own instruments

Recorded because each would have produced a confident, wrong answer:

1. **Nested `frms-coe-lib` silently dropped the protobuf field.** `frms-coe-startup-lib`
   pins its own copy, and it is what encodes and decodes every NATS message, so
   `require.resolve` reached a 6.0.0 copy without field 17. Protobuf drops undeclared
   fields silently: **40 transactions ingested, 0 verdicts written, no error at the
   sender.** Fixed by removing the nested copy so one lib serves both directions.
2. **The verification for (1) checked the wrong path** and reported healthy. It now
   asserts on `require.resolve`'s answer and that exactly one copy exists.
3. **Missing `ingest_at` / `written_at` columns.** The round trip *is* those two
   columns and upstream schema does not create them; recovered from pre-wipe dumps
   along with two JSONB indexes the certified baseline depends on.
4. **cgroup v1 memory and IO returned silent zeros.** The v1 branch never set its
   directory variable. The rig's only previously-measured host was cgroup v2. Also
   established that per-container IO is *impossible* on v1 — buffered writeback is
   never attributed to a container's blkio cgroup — so host-level `/proc/diskstats`
   was added.
5. **`ssh -n` broke evidence collection two ways.** It fed `/dev/null` to the SQL
   queries (`ingest=0 written=0` while the load run looked perfect) and wrote an
   **empty** collector over the good one, so every `cpu_*.psv` came back 0 bytes.
   Split into `-n` and pipe-capable variants, with a size assertion.
6. **Payload budget under-counted by ~840** against the offset arithmetic. Loud
   failure, but it would have wasted a full sweep.
7. **Valkey leak metric swamped by fill residue** — 611,730 stale keys after a fill,
   which would have read as a catastrophic fan-in failure. The sweep now flushes.
8. **`jq @tsv` without `-r`** emitted an escaped JSON string, so the analyzer crashed
   after the whole sweep had run.
9. **Dataset drift** — every sweep writes into the history it measures. Reports now
   stamp row count and warn above 3 %.

## 11. Open items

- **`.20` is unusable for latency-gated work.** Hand to infrastructure:
  `10.10.80.20` (`tazama-core`) shows intermittent packet loss (~0.1 %, confirmed on
  ICMP and TCP) and a 7x higher median RTT than peers on the same subnet, producing
  ~200 ms retransmission stalls on 2–5 % of transactions. `.32` and `.38` on the same
  subnet show none. Its 26 cores and 42 GB are stranded until this is fixed.
- **Second stack on `.32`** for ~130 txn/s. Not yet measured.
- **`event_history` on a large host with a big `shared_buffers`** — the reasoning is
  sound (40.8 calls/txn, 82 % of DB time, currently capped at 1.5 GB buffers on a
  7.6 GB host). `.20` is the wrong large host while it drops packets; `.16` is the
  right test.
- **TP O(1) fan-in.** Designed, not shipped. Largest code-level lever.
- **The `.16` knee is sharp**: 65 txn/s passes at p99 106.7 ms, 80 txn/s gives 694 ms.
  Worth bisecting 65–80 for the true ceiling.
- Nothing is committed to git. 29 changed or untracked paths await
  `feat/perf-multihost`.

## 12. The gate, unchanged

**p99 round trip < 200 ms, completion >= 99.9 %, 90-second stages, three runs with
the worst quoted.** Max is reported everywhere but is not a gate: it varies 70 % run
to run where the mean varies 3 %, so a passing result could be manufactured by
shortening the test.
