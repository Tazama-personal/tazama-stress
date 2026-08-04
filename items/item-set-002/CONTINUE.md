# item-set-002 — open

Starts 2026-08-04. Read `../item-set-001/CONTINUE.md` first: it holds the kept
changes, the reverted ones with reasons, and seven traps that each cost real time.

## What changed to open a new set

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

## Queued work, in evidence order

0. **Per-rule tail is now the whole problem.** Capture the slowest individual
   transactions and identify which rule stalled and why. Candidates: V8 major GC
   in a rule process, a cold Postgres buffer read, a pool checkout wait. None
   appear in CPU, memory or stage instrumentation as currently collected.

1. **Find the serialisation point.** At 24–30 txn/s latency goes 105 → 786 →
   7,776 ms while no service exceeds 41 % of its assigned CPU and the host sits at
   63 %. Memory and IO profiling were added specifically to look where CPU cannot.
2. **Per-rule tail.** The max gate is decided by the slowest of 34 rules. Capture
   the slowest individual transactions and find what those rules were doing.
3. **Deploy the two built-but-unshipped changes** from item-set-001 §4: the slim
   map to TADProc (~310 KB/txn of 730) and evaluation rows storing map identity
   (83 % of every row).
4. **Publish `frms-coe-lib` and rebuild** so the pool bound stops being a shim.
