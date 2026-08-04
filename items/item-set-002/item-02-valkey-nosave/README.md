# item-02 — Valkey RDB snapshotting off (KEPT — first result to meet the max SLA)

**Verdict: kept. Qualified throughput 0 → 12 txn/s under MAX round trip < 200 ms.**

## How it was found

The IO chart, added this iteration, showed a single bar: **Valkey writing 440 KB to
disk per transaction**, with every Node service at zero block IO. A cache writing
half a megabyte per transaction is not a cache.

```
save                     3600 1  300 100  60 10000     <- 60s if >=10,000 changes
appendonly               no
latest_fork_usec         23,406                        <- Valkey fully blocked
rdb_last_bgsave_time_sec 2                             <- child writes 61 MB
total_forks              142
dbsize                   293,529 keys
```

At 6 txn/s the platform issues ~210 Valkey writes/second, so the 10,000-change
threshold is crossed in ~48 seconds: **BGSAVE fires roughly every minute under any
load**. Valkey is single-threaded and every transaction touches it ~34 times
through the typology processor's fan-in, so a stall there multiplies straight into
transaction latency while affecting too few transactions to move the mean.

That matches the symptom exactly: the tail was **time-triggered, not
load-proportional** — max sat at ~275 ms whether the rate was 6 or 18 txn/s while
the mean stayed flat at ~68 ms.

## The change

```bash
docker exec tazama-valkey-1 valkey-cli CONFIG SET save ""
```

Valkey is a cache here: interim fan-in state carrying TTLs, plus a DataCache that
`rebuildCache()` reconstructs from `raw_history` when absent. Persistence buys
nothing and costs a periodic stop-the-world on the busiest hop.

Runtime change, no restart, reversible with `CONFIG SET save "3600 1 300 100 60 10000"`.
**Not yet persisted to the compose file** — a Valkey recreate restores the default.

## Result

| rate | max, RDB on | max, RDB off | |
|---:|---:|---:|:--|
| 6 txn/s | 216.8 ms | **168.2 ms** | ✅ |
| 12 txn/s | 544.3 ms | **185.2 ms** | ✅ |
| 18 txn/s | 260.4 ms | 438.1 ms | ❌ |
| 24 txn/s | 487.0 ms | 340.1 ms | ❌ |

Mean improved at every rate as well (24 txn/s: 102.4 → 80.7 ms). 100 % completion
throughout, zero fan-in leaks. `io.png` is no longer produced because there is no
block IO left to chart — independent confirmation the writes stopped.

## What is not settled

**18 txn/s went the wrong way** (260.4 → 438.1 ms). Max is a single sample per
stage, so one outlier decides a rate; 18 and 24 both need repeat runs before
either is called. The direction at 6 and 12 is consistent and large, which is why
this is kept.

**293,529 keys remain in the cache**, nearly all orphaned fan-in state from earlier
failed runs. They no longer cause fork pauses now that snapshotting is off, but
they are memory that never returns.

## Next

The remaining tail is fan-out amplification: a transaction completes only when all
34 rules answer, so its latency is the maximum of 34 draws. At 6 txn/s the slowest
rule averaged 3.7 ms with a max of 241.6 ms. Getting above ~12 txn/s under this
gate needs a single rule's worst case brought down, not more throughput.
