# The p99 floor was `.20`'s VM, not Tazama

**Measured 2026-08-06.** Identical images, identical databases, identical rates,
identical dataset. The only variable is which physical host runs the pipeline.

| host | rate | mean | p95 | **p99** | max | completion |
|---|---:|---:|---:|---:|---:|---:|
| `.20` core4 | 50 | 44.9 | 55.9 | **262.1** | 294.5 | 100 % |
| `.20` core4 | 65 | 53.4 | 81.2 | **263.0** | 472.1 | 100 % |
| **`.16` core5** | 50 | 42.6 | 63.5 | **116.2** | 210.1 | 100 % |
| **`.16` core5** | 65 | 50.7 | 78.5 | **137.1** | 389.2 | 100 % |

**p99 < 200 ms is met on `.16` at 65 txn/s with 100 % completion.** On `.20` it is
not met at any rate, including 10 txn/s.

## Why this took eight measurements to find

The p99 on `.20` was measured six times across four configurations: **260.4, 263.8,
263.1, 262.4, 262.1, 263.0 ms**. That invariance is what made it look like a
property of the pipeline. It was a property of the machine.

Eliminated first, each with evidence rather than argument:

| hypothesis | test | result |
|---|---|---|
| slow rule queries | `log_min_duration_statement=250ms` on both DBs | no rule query ever exceeded 250 ms; worst 6.9 ms on `.38` |
| Postgres checkpoints | checkpoint log | spread over 270 s, sync 0.001–0.025 s |
| TCP retransmission (200 ms RTO) | counter delta across a 60 s load window | **zero** on all three hosts |
| THP / memory compaction | `/proc/vmstat` | `compact_stall=0`, `thp_fault_fallback=0` on `.20` |
| periodic stall (cache TTL, GC, checkpoint) | time-clustering of slow transactions | spread across 48–71 of 90 one-second bins, not clustered |
| rule head-of-line blocking | rules `MAX_CPU` 1 → 4 (item-03) | p99 unchanged; p95 3x **worse** |
| delayed ACK on the DB path | `quickack 1` on `.20`↔`.32`/`.38` (item-04) | p99 unchanged |
| dataset drift between runs | control run at the largest dataset (item-05) | baseline reproduces; both rollbacks confirmed correct |

## The shape that identified it as a stall rather than load

The distribution is **bimodal with an empty gap**, which no amount of queueing
produces:

| rate | median | slow % | penalty over median (min/p50/max) | 100–200 ms dead zone |
|---:|---:|---:|---|---:|
| 26 | 37.3 | 1.75 % | 209 / **238** / 246 ms | 0.00 % |
| 42 | 38.3 | 4.02 % | 205 / **224** / 432 ms | 0.03 % |
| 50 | 37.4 | 2.07 % | 205 / **223** / 337 ms | 0.20 % |
| 65 | 43.5 | 3.62 % | 161 / **215** / 442 ms | 0.94 % |

A transaction either misses the event entirely (~37 ms) or pays a near-constant
~215 ms penalty (~260 ms). Some pay it twice (~430 ms). A fixed penalty and a raised
baseline give the same p99 and need opposite fixes, which is why `charts/scatter.png`
mattered more than any percentile here.

## Why the fan-out makes a rare host stall into a p99

A transaction completes only when the **slowest of 34** parallel rules answers, so
its latency is the maximum of 34 draws. If one rule has a 0.06 % chance of hitting
the stall, a transaction has `1 - (1-0.0006)^34 ≈ 2 %`. Measured: **2.07 %** at 50
txn/s. The fan-out is an amplifier, turning a per-rule 1-in-1700 event into a
per-transaction 1-in-50.

This is the same mechanism recorded in item-set-002 ("one rule's 1-in-1000 stall
becomes a transaction's 1-in-30"), now with the underlying cause located.

## Consequence for placement — the audit's warning was the relevant one

`AUDIT.md` §6 measured `.20` as the **worst-connected host in the rig**: 1.1–2.1 ms
RTT to the others with the highest jitter (up to 0.96 ms), against 0.33–0.45 ms among
`.32`/`.38`/`.16`/`.41`. It also measured `.20` as the **best** host for cores (26),
RAM (42 GB) and memory bandwidth (1665).

Stack A went to `.20` for the compute. That was the wrong trade: the pipeline is
latency-bound, not CPU-bound — it used 5.6 of 26 cores at 42 txn/s — so the host's
network behaviour dominated its core count.

**Corrected placement:** pipeline stacks belong on the well-connected hosts. `.16`
(25 cores, 30 GB) meets the SLA. `.20` should not carry a latency-gated stack until
its VM is explained.

## Open, and for the infrastructure owner

The ~215 ms penalty on `.20` is below the guest: not the database, not the
application, not TCP retransmission, not THP, and not fixable by any configuration
tried. Guest steal time reads 0.000, which does not exclude VMware-level stalls
(ballooning, co-tenant contention, or storage-path latency on the ESXi host) — those
are invisible to the guest by construction.

What to hand over: `.20` (`tazama-core`, 10.10.80.20) shows a reproducible ~215 ms
stall affecting ~2–4 % of network round trips, at any load, absent on `.16` and
`.32` on the same subnet.
