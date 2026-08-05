# item-14 — pool max 4 → 12 (REVERTED — 4 is an optimum, not a throttle)

**Verdict: reverted.** Larger pools did not relieve the choke; they re-created the
connection stampede the bound exists to prevent.

## Why it was tried

item-12 located the choking point: service rate saturates between 42 and 48 txn/s
and at 48 the latency climbs monotonically across the whole 90-second stage, which
is an unbounded queue. But **nothing was saturated** — host 76 % busy, TP at 38 %
of its 8 cores, Valkey 25 % of 1, busiest rule 17 %.

A system that cannot keep up while three-quarters idle is concurrency-limited. The
most plausible suspect was the pool bound of 4 introduced in item-set-001: each
rule is one Node process with three pools, and at 48 txn/s a rule handles ~48
messages/second, so in-flight demand could exceed 4 and queue on **connection
checkout** — which is invisible to CPU accounting and to `pg_stat_statements`,
since that times execution rather than checkout wait.

That also would have explained why `log_min_duration_statement=100ms` found no
slow queries during runs where transactions took seconds.

## Result

| rate | pool 4 | pool 12 | |
|---:|---:|---:|---|
| 30 txn/s | p99 253.3 ms | **1651.8 ms** | worse |
| 36 txn/s | p99 1377.2 ms | 562.1 ms | better |
| 42 txn/s | p99 4238 ms | **95 649 ms** | catastrophic |
| completion @ 42 | 100 % | **97.1 %** | verdicts lost |
| `too_many_clients` | **0** | **211** | exhaustion returned |
| Valkey leaks | 0 | **134** | |

The 30 and 36 figures disagree in direction and are within the noise this gate has
shown. The 42 txn/s result is unambiguous: 211 connection failures and 134 lost
verdicts, against zero of both at pool 4.

## What this establishes

**Pool size is a trade-off with an optimum near 4, not a throttle.** The bound is
not limiting throughput — it is what stops the system destroying itself under
burst. 12 × 3 pools × 33 rules is 1 188 provisionable against `max_connections`
600, and the herd finds that ceiling as soon as the rate is high enough.

**The choke between 42 and 48 txn/s remains unexplained, with a shorter candidate
list.** Ruled out so far:

| candidate | status |
|---|---|
| Postgres connection checkout | **refuted here** — larger pools are worse |
| CPU, or any service's worker cap | refuted — nothing above 38 % of assigned |
| NATS | refuted — 3 % of 16 cores, and it is Go, not single-threaded |
| database query time | refuted on this dataset — 13 ms of a 154 ms p99, slowest query mean 1.24 ms |
| **single Node event loop per rule** | **open** — one process per rule, ~48 msg/s each at the choke |
| **TP fan-in serialising on Valkey** | **open** — 34 sequential round trips per transaction against a single-threaded server |

Recorded so that "try bigger pools" is not retried: it has now been measured, and
it costs verdicts.
