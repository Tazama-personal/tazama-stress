# item-09 — second rule shard on `.34` (REVERTED — closes the horizontal-scaling route)

**Verdict: reverted. Certified rate went 24 → 0 txn/s.** The change did exactly
what it was designed to do and still made the system worse.

## Why it was retried

item-16 in item-set-001 tried this and reverted it, recording **two** causes:

> every rule message now costs 2 cross-host NATS hops, and 66 procs × 3 pools × 10
> ≈ 1 980 potential connections vs 600

The second cause is gone: pools are bounded to 4 (item-set-001 §2), so the ceiling
is 792 provisionable against measured concurrent use of 3–9. `too_many_clients`
read **0** throughout this run. This retry isolates the first cause.

`.34` was 16 cores at load average **0.00**, and the sharded rules reach Postgres
**locally**, which removes a network hop from every rule query — so this was the
most favourable version of the idea available.

## The mechanism worked

Correctness verified before measuring: 40/40 transactions, 31 typologies each.
Identical `FUNCTION_NAME` means NATS load-balances across the queue group rather
than duplicating, and it did.

| @ 24 txn/s | no shard | sharded |
|---|---|---|
| rule CPU on `.32` | 87.6 ms/txn | **50.3** (−43 %) |
| total core CPU | 278 ms/txn | **250** |
| core host busy | 49.4 % | **44.6 %** |

43 % of rule CPU left the constrained host. The premise held.

## And latency got worse

| | no shard | sharded |
|---|---|---|
| p99 @ 24 txn/s | **161.6 ms** ✅ | **205.7 ms** ❌ |
| p99 @ 30 txn/s | 225.9 ms | **1191.9 ms** |
| p99 @ 36 txn/s | — | 1011.0 ms |

100 % completion at every rate, zero fan-in leaks, zero `too_many_clients`.

## What this closes

**The cross-host hop costs more than the freed CPU buys, and no amount of pool
tuning changes that.** A rule takes ~3 ms of work; adding a network round trip in
each direction is a large fraction of that, and because a transaction waits for
the *slowest of 34* rules, the added latency compounds through the fan-out rather
than averaging out.

That closes horizontal scaling of the rule tier as a route to higher throughput on
this architecture. It is the second time this has been measured, now with the
connection cause eliminated, so the remaining cause is isolated and structural.

**Consequence for the 100 txn/s question.** The three candidate routes were fewer
typologies, more cores in one box, or a second host. This run removes the third:
more hosts do not help while every rule message pays a cross-host round trip. What
remains is fewer typologies per transaction (31 × 34 = 283 rule-instances is the
cost driver) or a single larger host.

Revert is one command: `docker compose -p tazama-shard down` on `.34`.
