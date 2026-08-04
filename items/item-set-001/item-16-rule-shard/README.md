# item-16 — Second rule shard on .34 (NEGATIVE result, reverted)

**Change applied:** all 33 rule processors started a second time on `10.10.80.34` with
**identical `FUNCTION_NAME`** values, so NATS queue groups load-balance across both hosts.
`SERVER_URL` → `10.10.80.32:14222` was the only edit needed; the rules' DB config already
pointed at `10.10.80.34`, which became local. Compose at `/opt/tazama-shard/` on `.34`.

**Why:** `.32` was the CPU wall (14 % idle, run queue 75) while `.34` sat at **load 0.01
with 16 cores and 27 GiB free**. Rules were the largest consumer (~560 % combined) and shard
horizontally via queue groups, so this used existing hardware rather than buying more.

## Sharding was correct — verified, not assumed

The failure mode to rule out was *duplication* (both shards processing every message, so each
rule runs twice and TP's 34-result fan-in gate breaks):

| check | result |
|---|---|
| messages published per txn | **71.0** (was 74.2 with one shard — unchanged) |
| delivered ÷ published | **1.00** (2.0 would mean duplication) |
| completion on a 400-txn probe | **400/400** |

Queue groups behaved exactly as documented. **The mechanism works.**

## And it offloaded .32 as intended

| host | before | with shard |
|---|---|---|
| `.32` idle | 14 % | **41 %** |
| `.34` idle | 81 % | 62 % |

## But throughput got worse

| rate | completion | RT mean | item-15 (same workload) |
|---|---|---|---|
| 60/s | **97.7 %** | 247.7 | 100 %, **82.5** |
| 72/s | 95.9 % | 318.7 | 100 %, 577.5 |
| 84/s | 95.1 % | 7 764.8 | — |
| 96/s | 99.3 % | 15 786.7 | — |

**Qualified 60 → 0.** Completion fell below the gate at every rate, with 100 leaked fan-in
sets and 346 `too many clients` errors.

## Why it lost, despite freeing CPU

1. **Every rule message now costs two cross-host NATS hops.** A rule on `.34` receives from
   the broker on `.32`, then publishes its result back. At 34 rules × 2 hops per transaction
   that is ~68 extra network legs, and latency — not CPU — was what the SLA measures.
2. **Doubled pool demand.** 66 rule processes × 3 pools × `max: 10` ≈ 1 980 potential
   connections against `max_connections = 600`. At 60 txn/s only 195 were actually open, so
   this did not bite there — but it is what produced the 346 errors at 84–96 txn/s.
3. **More contention on the singletons.** Valkey, NATS and TP still live on `.32` and now
   serve twice as many rule clients.

**Reverted** (`docker compose -p tazamashard down`). item-15 remains the best configuration.

## What this tells us about scaling further

Horizontal rule sharding is mechanically sound but **latency-negative across hosts** on this
topology, because the broker and the fan-in state (Valkey) stay centralised on `.32`. To
actually benefit, a second host needs to be more than a rule farm:

- co-locate a NATS cluster node so rule↔broker traffic stays local, **or**
- keep the rule tier on one host and instead give `.32` more vCPU, **or**
- reduce per-transaction rule work (fewer rules per typology, or fix the remaining
  `::timestamptz` casts) so 16 cores go further.

Adding cores to `.32` is the cheapest of the three and is the recommended next step.
