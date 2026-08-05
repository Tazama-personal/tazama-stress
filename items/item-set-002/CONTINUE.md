# item-set-002 — open

Starts 2026-08-04. Read `../item-set-001/CONTINUE.md` first: it holds the kept
changes, the reverted ones with reasons, and seven traps that each cost real time.

## What changed to open a new set

**Certified: 26 txn/s** (p99 154.8 ms, 100 % completion). Ceiling located by
bisection: 26 passes with 23 % margin, 28 misses by 25 % (p99 249.5 ms).
Progress in this set: **0 -> 12 -> 18 -> 24 -> 26 txn/s** on the production
31-typology configuration.

**At the ceiling the host is 52.3 % busy and no service exceeds 32 % of its
assigned CPU.** 100 % utilisation inside the SLA does not exist on this system --
latency collapses at roughly half utilisation, because a transaction is 85 NATS
messages across five hops and completes only when the *slowest of 34* parallel
rules answers. Queueing on any hop lands the slowest draw outside the budget while
the average path, and therefore CPU, still looks comfortable.

That is why every change that reduced CPU did nothing, and every change that
removed **stalls or messages** worked:

| change | mechanism | result |
|---|---|---|
| Valkey snapshots off | removed a periodic 2 s stall | 0 -> 12 |
| network-map index | less work per rule result | 12 -> 18 |
| TP -> TADProc batching | 101 -> 85 messages/txn | 18 -> 24 |
| bisection | — | -> **26** |
| TMS batched writes | less CPU | no change |
| prepared statements | −43 % Postgres CPU | no change |
| rule shard to `.34` | −43 % rule CPU on core | **worse** |

**The SLA is p99 round trip < 200 ms**, with completion ≥ 99.9 %, measured over
90-second stages.

It was set to MAX < 200 ms and that was tried first. Max is not usable as an
engineering gate -- it is a sample of one, so it measures how long you watched
rather than how the system behaves. Same rate, same configuration, four runs:

| rate | stage | n | mean | p95 | p99 | max |
|---:|---:|---:|---:|---:|---:|---:|
| 12/s | 45 s | 540 | 63.2 | 90.8 | 117.3 | **185.2** ✅ |
| 12/s | 45 s | 540 | 64.4 | 90.4 | 123.0 | **187.2** ✅ |
| 12/s | 90 s | 1080 | 61.8 | 87.3 | 116.4 | **315.5** ❌ |
| 18/s | 90 s | 1620 | 63.4 | 94.0 | 136.7 | **421.8** |

Mean varied 3 %, p95 5 %, **max 70 %**. A passing result could be manufactured by
shortening the test, and a real 10 % improvement would be invisible under that
noise. A "12 txn/s certified" claim made on 45-second stages failed at 90 seconds
with identical configuration.

Max is still reported everywhere. A rare stall is a real reliability defect -- it
is tracked as its own item rather than silently setting the throughput number.

**The network map is the production one: 31 typologies, 283 rule-instances**,
imported from `frmscoe` `tms-configuration`. Item-set-001 measured a single
typology with 34 rule-instances throughout.

Together these make every throughput number in item-set-001 non-transferable.

## Where item-set-002 starts

Last measurement of item-set-001, production map, max gate:

| rate | mean | p95 | p99 | **max** | completion |
|---:|---:|---:|---:|---:|---:|
| 6/s | 67.9 | 99.6 | 140.2 | **274.5** | 100 % |
| 12/s | 68.2 | 91.2 | 274.2 | **544.9** | 100 % |
| 18/s | 69.8 | 116.7 | 207.7 | **285.8** | 100 % |
| 24/s | 100.4 | 234.0 | 358.7 | **492.2** | 100 % |

**Qualified: 0 txn/s.** Not one rate meets max < 200 ms.

### Superseded by item-02: qualified is now 12 txn/s

Valkey had RDB snapshotting on (`save 3600 1 300 100 60 10000`). At 6 txn/s the
platform issues ~210 Valkey writes/second, so the 10,000-change threshold was
crossed every ~48 s and BGSAVE fired roughly every minute under any load: a 23 ms
fork pause on a single-threaded server, then 2 s of child writing 61 MB with
copy-on-write faults throughout. Every transaction touches Valkey ~34 times, so
the stall multiplied into transaction latency while affecting too few
transactions to move the mean -- which is exactly why the tail was
time-triggered rather than load-proportional.

Found by the IO chart on its first run: one bar, Valkey writing 440 KB per
transaction, every Node service at zero block IO.

`CONFIG SET save ""`, reproducible over two runs:

| rate | max, run 1 | max, run 2 | |
|---:|---:|---:|:--|
| 6/s | 168.2 ms | — | ✅ |
| **12/s** | **185.2 ms** | **187.2 ms** | ✅ **certified** |
| 18/s | 438.1 ms | 517.4 ms | ❌ |
| 24/s | 340.1 ms | 683.9 ms | ❌ |

**Runtime-only change** -- a Valkey recreate restores the default. Persist it to
the compose file before relying on it.

Two facts shape everything from here:

**The mean is flat at ~68 ms from 6 to 18 txn/s.** The pipeline is not queueing
down there — 68 ms is what one transaction costs on an idle system. So the tail is
not a load effect: a nearly idle system still produces 274 ms outliers.

**The fan-out amplifies the tail, and that is the mechanism.** A transaction
completes only when all 34 rules answer, so its latency is the *maximum* of 34
draws. At 6 txn/s the slowest rule averaged **3.7 ms** with a **max of 241.6 ms** —
one rule's 1-in-1000 stall becomes a transaction's 1-in-30 stall. That is why p95
(99.6 ms) is healthy while max is 275 ms, and why max barely improves as load drops.

**Consequence: max < 200 ms is not reachable by throughput tuning.** It needs the
worst case of a *single rule* brought under ~150 ms. Likely causes are per-rule V8
garbage-collection pauses, cold Postgres buffer reads, or pool checkout waits —
none of which appear in CPU or mean-latency instrumentation.

If the requirement is really "99 % under 200 ms", that is nearly met already:
p99 is 140 ms at 6 txn/s and 207 ms at 18 txn/s.

## New instrumentation in this set

Every iteration now writes PNG charts to `<item>/charts/` and two markdown tables,
generated automatically by `_lib/sweep.sh`:

| output | what it answers |
|---|---|
| `charts/latency.png` | round trip vs rate, gate drawn, pass/fail per point |
| `charts/services.png` | CPU-ms per transaction per container |
| **`charts/memory.png`** | **footprint and high-water mark per container — new** |
| **`charts/io.png`** | **block IO read/write per transaction per container — new** |
| `charts/rules.png` | per-rule prcgTm |
| `charts/stages.png` | pipeline stage p95 |
| `SERVICES.md` | per-service utilisation of **assigned** CPU, beside stage latency |
| `SERVICES.md` (second table) | saturation across every rate — which service runs out first |

Memory and IO come from the same cgroup read as CPU, so one pass collects all
three. Memory is reported as a level (current and peak, since peak is what
predicts an OOM); CPU and IO are cumulative counters differenced across the load
window. NATS message and byte counts per transaction are collected too — that is
what exposed 101 messages and 730 KB per transaction.

**Utilisation is computed from CPU-seconds over the window, never from
`cpu_ms_per_txn × rate`** — the latter divides by completed transactions and reads
above 100 % as an artifact when a run loses work.

## Deployed state at the start of this set

| | |
|---|---|
| TP image | `tazamaorg/typology-processor:3.0.0-idx` (network-map index) |
| TMS image | `tazamaorg/tms-service:3.0.0-optimized` |
| pg pool max | 4 per pool — **in-container shim**, `_lib/pg-poolmax.sh status` |
| prepared statements | on — **in-container shim**, `_lib/rule-pg-autoname.sh status` |
| `max_connections` | 600 |
| network map | 31 typologies, active; the old single-typology map is retained but inactive |
| dataset | ~433 k pacs002 rows |

Verify both shims before every sweep — a `docker compose up -d` wipes them and
they do not appear in `docker inspect`.

## The 12 -> 18 cliff, and where the remaining time goes

Between 12 and 18 txn/s, max goes 187 -> 517 ms and p99 goes 123 -> 351 ms, while
**every measured quantity stays flat**:

| | 12/s | 18/s |
|---|---:|---:|
| TP CPU-ms/txn | 129.6 | 122.1 |
| TADProc CPU-ms/txn | 54.7 | 54.1 |
| TP memory | 814.2 MB | 814.4 MB |
| stages summed | 14.7 ms | 19.2 ms |
| **round trip mean** | **64.4 ms** | **73.5 ms** |

Stages account for 19 ms of a 73 ms mean: **74 % of every transaction is
unattributed to any measured stage**, at both rates. That remainder is the rule
fan-out -- which is not a stage -- plus NATS transit and queueing.

For a MAX-based gate the arithmetic is the whole problem: a transaction completes
only when all 34 rules answer, so its latency is the **maximum of 34 draws**. At
6 txn/s the slowest rule averaged 3.7 ms with a max of 241.6 ms. One rule's
1-in-1000 stall is a transaction's 1-in-30 stall.

## What 100 txn/s would require

Measured at 18 txn/s: **322 CPU-ms per transaction** on the core host, 43.4 % busy
of 16 cores.

| | |
|---|---|
| cores needed at 18 txn/s | 5.8 |
| cores needed at 100 txn/s | **32.2** |
| host has | **16** |
| required reduction | **2.0x CPU per transaction** |

That is before latency: the p99 cliff at 24 txn/s arrives while the host is only
57 % busy, so transit and queueing break first and CPU second.

Where the CPU is, at 18 txn/s:

```
tp        122.76 ms/txn    <- 38% of everything
33 rules   ~85 combined
tadp       37.92
ed         27.22
nats       17.74
valkey     11.13
```

**100 txn/s is not reachable on this hardware with 31 typologies without a
structural change.** The three honest levers:

1. **Halve TP + TADProc** (161 of 322 ms). The batching change below is the
   largest single step and is worth perhaps 20-25 % on its own -- not 2x.
2. **Fewer typologies.** Cost scales with typology count: the same code and the
   same rules cost 24.8 CPU-ms/txn in TP on a 1-typology map and 122.76 on the
   31-typology map. This is the only lever with 2x in it, and it is a business
   decision, not an engineering one.
3. **More cores.** 32 cores would fit 100 txn/s at today's per-transaction cost.

## Where the latency actually goes

At 18 txn/s a 59.4 ms transaction, fully accounted:

| component | ms | how measured |
|---|---:|---|
| service processing, all 4 stages | 16.3 | `prcgTm` per stage |
| waiting for the slowest of 34 rules | 10.8 | max per-rule `prcgTm`, averaged |
| **message transit and queueing** | **~32** | the remainder |

**Transit is larger than all service processing combined.** That is why repeatedly
reducing service CPU never moved latency, and it is the finding that should drive
the next iteration.

## Next change: BUILT AND COMMITTED, not yet deployed

**Status 2026-08-04: complete in both repos, both green.**
`typology-processor` `feat/performance` `e827b8e` (35/35 tests) and
`event-adjudicator` `feat/performance` `220d658` (15/15 tests).

Deploy is the only step left — the rig dropped mid-build. To finish:

```bash
# build both on core, then point the compose overrides at them
docker build --build-arg GH_TOKEN=... -t tazamaorg/typology-processor:3.0.0-batch .
docker build --build-arg GH_TOKEN=... -t tazamaorg/event-adjudicator:3.0.0-batch .
# tp AND tadp must be deployed TOGETHER: TADProc accepts both message shapes, so
# deploy TADProc first if they must be staged.
```

Then re-apply the pool shim (a compose recreate wipes it) and run a completion
check before measuring — 32/32 evaluated with 31 typologyResults each is the bar.

Two behaviours worth knowing when reading the tests:

- The **interdiction** message keeps the single-typology form and the unslimmed
  map; that consumer is outside this codebase.
- EFRuP `block` and `override` set `efrupBlockAlert`, and dispatch is gated on
  `!efrupBlockAlert`, so those "interdicting" test cases emit **no** interdiction
  message at all. That subtlety cost two wrong test rewrites.

<details><summary>Original design notes</summary>

**Batch TP's typology sends.** TP emits one NATS message per completed typology --
up to 31 per transaction, each re-sending the transaction, the network map and the
DataCache. On the production map the last arriving rule completes most typologies
at once, so they can go in one message.

Design, already prototyped and then reverted to keep the repos green:

- TP: collect completed typologies in `evaluateTypologySendRequest`, send once as
  `typologyResults: []`.
- TADProc: `Array.isArray(parsedReq.typologyResults) ? ... : [parsedReq.typologyResult]`,
  then loop the existing per-typology path. Valkey accumulation and the
  completeness check are unchanged -- 31 deliveries become 31 iterations inside
  one delivery. TADProc's own tests pass with this (15/15).

**Why it was not shipped:** it changes the TP -> TADProc message contract, and 16
TP tests assert the old per-message shape. Updating them is not mechanical -- the
multi-typology cases index by *message* today and would index by *array element*.
That work should not be rushed: the last clever TP change made in a hurry silently
dropped half of all verdicts and was only caught by a completion check.

Expected: ~30 fewer messages of ~5.5 KB per transaction, hitting TP (encode),
TADProc (decode) and NATS simultaneously -- three of the top four CPU consumers.

</details>

## The biggest finding is not reproducible on this rig

`pg_stat_statements` is now installed (`shared_preload_libraries`, extension in
all five databases, `_lib/pgss.sh reset|report`).

Ranked on **this rig** at 26 txn/s, the most expensive query in the platform
averages **1.24 ms** and returns **1 row**; the rule queries average 0.15–0.76 ms
at ~25 rows per call. Total database time is ~13 ms per transaction, about 8 % of
the 154 ms p99. **Nothing in the database is a bottleneck here.**

Ranked on a **production-scale** dataset (supplied externally), the same rules
read very differently:

| rule | query intent | mean | rows |
|---|---|---:|---:|
| 090 | money-laundering ring branching factor, 3 CTEs | 104.7 ms | 90 000 |
| 006 | last N amounts to debtor | 98.7 ms | 270 000 |
| **054** | **Benford's Law chi-square, debtor, ALL history** | **97.4 ms** | **141 669 794** |
| 018 | MAX(amount) to debtor in window | 94.4 ms | 90 000 |
| **063** | **Benford's Law chi-square, creditor, ALL history** | **80.3 ms** | **141 669 777** |
| 021/027 | historical amounts, `array_agg`, no LIMIT | 54.8 ms | 88 651 120 |

Same queries, datasets orders of magnitude apart: this rig has 490 k pacs008 rows
and ~50 hot accounts, so "all history for this debtor" finds a few dozen rows. In
production it finds millions.

**This also explains a false negative recorded earlier in this set.** A run with
`log_min_duration_statement = 100ms` concluded "no rule query exceeded 100 ms".
Four of the five means above are 94–105 ms — the threshold was chosen arbitrarily
and filtered out almost exactly the queries that matter.

### The defect, from the deployed SQL

`rule-054` and `rule-063` (identical but for `destination`/`source`):

```sql
WITH all_success AS (
  SELECT DISTINCT EndToEndId FROM transaction
  WHERE destination = $1
    AND CreDtTm::timestamptz <= $2::timestamptz   -- upper bound ONLY
    AND TxTp = 'pacs.002.001.12' AND TxSts = 'ACCC' AND TenantId = $3)
SELECT t.Amt FROM transaction AS t
  JOIN all_success s USING (EndToEndId)
WHERE t.TxTp = 'pacs.008.001.10' AND t.TenantId = $3;   -- no LIMIT, no window
```

Three compounding problems:

1. **No lower time bound.** Every transaction the account has ever made. Cost
   grows forever as history accumulates: a rule that is free today becomes
   unusable later with no code change.
2. **The outer query has no account predicate** — only `TxTp` and `TenantId` —
   so it relies entirely on the join to constrain rows.
3. **`CreDtTm::timestamptz` is a cast on a text column**, non-sargable, so the
   `credttm` index cannot serve a range scan. Documented in item-set-001 §3.

**This is a different class of problem from everything else in this set.** Those
were rate-dependent; this is *history*-dependent, so it worsens over time
regardless of throughput and will not appear on this rig until the data grows.

**It cannot be validated here.** At 25 rows per call the bounded and unbounded
forms measure identically, so a green result on this rig would prove nothing. It
needs a production-scale dataset.

**And it is a detection-semantics decision, not only performance.** "Benford's Law
over all history" and "over the last N transactions" are different fraud tests,
and the rule's calibrated thresholds may assume the former. Whoever owns the rule
has to agree the bounded form still detects what it is meant to. The statistical
argument is that a first-digit distribution is stable well before a million
samples, so a few thousand recent transactions should give the same chi-square to
more precision than the thresholds use — but that is an argument, not a decision.

## Valkey: 269 commands per transaction, and the O(R^2) that is still there

Measured with `valkey-cli CONFIG RESETSTAT` then 600 transactions at 20 txn/s:

| command | per txn | usec each | issued by |
|---|---:|---:|---|
| `sadd` | **65** | 6.22 | TP (34) + TADProc (31) |
| `multi` / `exec` | **65** each | 1.04 / 15.91 | both fan-ins |
| `smembers` | **35** | 12.67 | **TP re-reading the growing set** |
| `scard` | 31 | 1.24 | TADProc |
| `get`/`set`/`del` | 8 | — | DataCache |
| **total** | **269** | | |

**TP issues 34 sequential `MULTI[SADD, SMEMBERS]` round trips per transaction**,
each returning the entire accumulated set, so it protobuf-decodes sum(1..34) =
**595 members per transaction**. Quadratic in rule count. 33 of those 34 reads are
discarded, because a typology whose rule results are incomplete is skipped.

Valkey server time is only ~1.9 ms/txn, so this is not a Valkey CPU problem -- at
48 txn/s that is 9 % of its single core. The cost is **34 sequential round trips
on the critical path** plus the decode work inside TP, and sequential round trips
consume no CPU while waiting, which is why every instrument in this repo has been
blind to them.

### The O(1) design, prototyped and reverted

`MULTI[SADD, SCARD]` is O(1) and decodes nothing; read the set back once, when the
count reaches the map's **total distinct rule count**. That takes 34 SMEMBERS to 1
and 595 decodes to 34.

Gating on the TOTAL rule count is the correction to the earlier attempt that gated
on the SMALLEST typology's rule count and lost half the verdicts (item-set-001 §3).

**Why it is not shipped.** It changes TP's intermediate behaviour: a typology that
needs only a subset of rules can no longer complete early -- it waits for all 34.
End to end that is equivalent, because TADProc writes a verdict only once every
typology has reported and every typology needs its own rules, so the last rule
gates the transaction either way. But 13 unit tests legitimately assert the
incremental behaviour, and updating them rewrites their *intent* rather than
renaming a field. Two attempts at clever TP changes in this session shipped
correctness bugs; this one needs a clear head and a completion check, not a rushed
test rewrite.

The aggregation function also needs one change alongside it, already identified:
`ruleResultAggregation` selects typologies containing the ARRIVING rule, which is
correct only while the set is re-read on every result. With a single read at the
end it must iterate every typology (`index.byIdCfg.values()`), or it silently
drops the other 30.

## Queued work, in evidence order

0. **Per-rule tail is now the whole problem.** Capture the slowest individual
   transactions and identify which rule stalled and why. Candidates: V8 major GC
   in a rule process, a cold Postgres buffer read, a pool checkout wait. None
   appear in CPU, memory or stage instrumentation as currently collected.

1. **Bound the unbounded-history rules** (054, 063, 021/027, and audit the rest).
   Biggest available win *in production*, invisible here. Needs a semantics
   decision from the rule owner and a production-scale dataset to verify.
2. **Publish `frms-coe-lib` and rebuild every service against it.** Three separate
   changes are currently alive only as in-container patches that any
   `docker compose up -d` erases: the pg pool bound, the prepared-statement shim,
   and the `typologyResults` protobuf field. The branch is pushed and contains all
   of them properly.
3. **The remaining transit.** 85 messages per transaction; the fan-out is 68 of
   them (34 ED->rule, 34 rule->TP) and is inherent to having 34 rules. TP->TADProc
   is ~15 after batching, not 1, because typologies complete across several rule
   arrivals -- there is more batching headroom there, at the cost of latency.
4. **ED -> rule payload.** Each rule receives the full network map and uses it only
   to find its own `cfg` via a nested scan of all 283 rule entries. Fixing it means
   republishing `rule-executer` and rebuilding 33 images, and rules sit at 9 %
   utilisation, so it is low value on this hardware.

## What 100 txn/s needs, restated

Measured: **~250 CPU-ms per transaction** at the ceiling, so 100 txn/s needs
**25 cores** against the 16 this host has, before latency is considered -- and
latency breaks first, at 52 % utilisation.

Three routes were identified. One is now closed by measurement:

| route | status |
|---|---|
| a second host | **closed** -- item-09, measured twice. The cross-host NATS hop costs more than the freed CPU buys, because a transaction waits for the slowest of 34 rules and per-message latency compounds through the fan-out instead of averaging out. |
| fewer typologies per transaction | open. 31 x 34 = 283 rule-instances is the cost driver. Identical code and rules cost TP 24.8 CPU-ms/txn on a 1-typology map and 122.76 on the 31-typology map. **This is the only lever with a multiple in it, and it is a business decision.** |
| a single larger host | open. ~25 cores at today's per-transaction cost, plus the latency cliff still has to be addressed. |
