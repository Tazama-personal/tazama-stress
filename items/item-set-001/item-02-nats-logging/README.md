# item-02 — Stop NATS trace-logging every message; enable monitoring

**Change applied:** NATS server command `["-DVV"]` → `["-m", "8222"]` in
`docker-compose.base.infrastructure.yaml`, then recreate the `nats` container.

**Why:** `-D` is debug and `-VV` is doubled protocol trace, so the broker was
writing a log line for **every message it routed**. One pacs.002 fans out to
~70 NATS messages (1 in, 34 to rules, 34 back, 1 to TADProc), so at 14 txn/s
that is roughly **1 000 log lines per second** of pure overhead on the hot path.
Nothing consumed them.

Replacing the flags with `-m 8222` also fixes a real blind spot: port 8222 was
already published to the host as 18222, but nothing was listening inside the
container, so `/varz`, `/connz` and the **slow-consumer counters were
unobservable**. Slow-consumer disconnects are the documented failure mode for
core NATS (no acks, no persistence, no redelivery), and until now we could not
see them.

**Risk:** recreating the broker drops all client connections; the 44 services
reconnect automatically via `frms-coe-startup-lib`. In-flight messages are lost,
so this is done between measurement runs, never during one.

**Expected effect:** higher drain rate (less broker CPU and I/O per message),
therefore lower round-trip latency at a given arrival rate. No change to
completion ratio, which is already 100 %.

## Verification and one operational lesson

After recreating the broker, `/varz` responds for the first time — the blind spot
is closed:

```json
{"version":"2.14.3","debug":null,"trace":null,"slow_consumers":0,
 "connections":374,"subscriptions":695,"max_payload":1048576}
```

`debug` and `trace` are now null (off), and we can finally watch
`slow_consumers` — the documented failure mode for core NATS.

**Lesson learned:** a functional check run ~12 s after the recreate showed
8 of 10 `pacs.008` posts returning HTTP 500 while `pacs.002` returned 200 and all
10 transactions still produced verdicts (the generator embeds `DataCache` inline
in the pacs.002, so the pipeline survives a missing cache entry). Re-checking a
minute later: **0 errors, 60/60 on both message types**, and TMS logs clean. The
500s were transient reconnection fallout, not a regression.

Takeaway for the runbook: **after recreating NATS, allow ~60 s for all 44 services
to re-establish subscriptions before trusting any measurement.** The broker
recreate is not zero-downtime.

## Result

| rate | completion | RT p50 | RT p95 | typology p95 |
|---|---|---|---|---|
| 8/s  | 100 % | 48.3 | **75.9** ✓ | 12.0 |
| 16/s | 100 % | 50.1 | **71.0** ✓ | 9.5 |
| 24/s | 100 % | 49.9 | **96.1** ✓ | 13.8 |
| 30/s | 100 % | 61.8 | **142.2** ✓ | 35.3 |
| 36/s | 100 % | 78.3 | 217.0 ✗ | 58.7 |
| 42/s | 100 % | 143.7 | 438.5 ✗ | 155.0 |
| 48/s | **94.9 %** | 23 866 | 29 707 ✗ | 3 997 |

**Qualified rate 24 → 30 txn/s.** Round-trip p95 at 8 txn/s fell from 119.2 ms to
**75.9 ms (−36 %)**, and p50 roughly halved (85 → 48 ms) — removing ~0.75 core of
broker trace-logging shortened every transaction, not just the queued ones.

## The 48 txn/s cliff is the original defect resurfacing

At 48 txn/s the pipeline collapses rather than degrades, and three independent
counters agree exactly:

```
missing evaluations      : 1440 - 1367 = 73
leaked Valkey fan-in sets:            73   (type=set, ttl=-1, all card=34)
"too many clients" errors:            73
```

This is the *same* mechanism proved during the initial investigation: all 34 rules
complete and land in Valkey, TP passes its gate, then its uncached
`getTypologyConfig()` SELECT cannot get a Postgres connection, so it throws before
publishing and before `deleteKey`. Postgres held 85 of 200 connections at 30 txn/s,
so 48 txn/s exhausts the pool.

**Connection capacity is therefore the ceiling above ~42 txn/s**, and it is queued as
a later item. It is not yet the binding constraint at 30–36 txn/s — CPU on ED and
TADProc is (item-03).

*(Note: the leak counter originally took ~10 minutes because it issued two
`docker exec` calls per key. Replaced with a single Lua `EVAL` round-trip: 0.9 s.)*

## ⚠ Attribution caveat — this measurement is confounded

A second change landed mid-run, made outside this exercise. Timeline (PKT):

| time | event |
|---|---|
| 17:35 | NATS recreated with `-m 8222` (this item) |
| ~17:47 | item-02 sweep begins |
| **17:57** | **`tazama-tms-1` switched from `tms-service:3.0.0` to `tms-service:3.0.0-optimized`** |
| 18:06 | item-02 sweep ends |

The lower rates in this sweep ran against stock TMS and the higher rates against
the optimized TMS image (built 17:35, container started 17:57). **The 24 → 30 txn/s
gain therefore cannot be attributed to the NATS change alone** — some share belongs
to the new TMS image.

What is still safe to claim:

- The NATS change is independently justified: the broker was measured at 70–81 % of a
  core purely on trace logging, and `/varz` monitoring went from unavailable to live.
- The 48 txn/s collapse and its three agreeing counters (73/73/73) are unaffected by
  which TMS image was running — that mechanism is Postgres connection exhaustion.

To restore clean attribution, a re-baseline of the current full configuration is
required before any further isolated claims are made.
