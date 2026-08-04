# item-01 — Scale the Typology Processor's worker pool

**Change applied:** `MAX_CPU` on `typology-processor` **2 → 8** (`env/tp.env`),
then recreate the `tp` container.

**Why — this is the measured bottleneck, not a guess.** Sampling per-container CPU
during the baseline's 10 txn/s window (see
`item-00-baseline/evidence/cpu-under-load.txt`):

```
252.29% tazama-tp-1   29.00% tazama-nats-1  26.22% tazama-ed-1  23.41% tazama-tadp-1
231.28% tazama-tp-1   31.42% tazama-nats-1  24.98% tazama-ed-1  10.19% tazama-tadp-1
```

TP runs `MAX_CPU=2`, so it forks 2 workers and can consume at most ~200 % CPU.
It was observed at **231 % and 252 %** — saturated — at an arrival rate of only
10 txn/s, while every other service stayed below 40 % and total container CPU was
far under the 1600 % the 16-vCPU host offers. **The host was never the limit;
TP's own worker cap was.** It also holds 731 MiB against 50–190 MiB elsewhere.

The baseline knee sits exactly there: round-trip p95 is 145 ms at 8 txn/s and
234 ms at 10 txn/s.

**Mechanism.** TP's fan-in issues `MULTI[SADD, SMEMBERS]` and protobuf-decodes the
*whole growing member set* on **every** rule result. For 34 rules that is
Σ(1..34) = **595 decodes per transaction** — roughly 5 950 decodes/sec at
10 txn/s, in one service. The work is O(R²) in the rule count and cannot be
configured away; it can only be spread across more workers.

**Why more workers is safe here.** Each forked worker subscribes to the same NATS
subjects with `{queue: FUNCTION_NAME}`. Same name → same queue group → NATS
load-balances rule results across workers rather than duplicating them. The fan-in
state lives in Valkey, not in process memory, precisely so any worker can
accumulate any transaction's results. Sharding is correct by design.

**Expected effect:** the knee moves well right of 8 txn/s. Completion should stay
100 %, and the round-trip p50 should stay flat (~95 ms) since per-transaction
processing time is unchanged — it is the queueing that should disappear.
