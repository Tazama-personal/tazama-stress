# item-03 — Give Event Director and TADProc more than one worker

**Change applied:** `MAX_CPU` **1 → 4** on both `event-director` (`env/ed.env`) and
`event-adjudicator`/TADProc (`env/tadp.env`), then recreate `ed` and `tadp`.

**Why:** with TP unblocked by item-01, per-container CPU at a sustained 30 txn/s
(`item-01-tp-workers/evidence/cpu-after-at-30tps.txt`) shows Event Director as the
next service to run out of room:

```
tp    305-366%   cap 800%   headroom
tms    79-85%    cap 200%   headroom
nats   70-81%    (item-02 removes this)
ed     64-77%    cap 100%   <-- approaching its SINGLE-worker ceiling
tadp   24-37%    cap 100%   next after that
```

Both run `MAX_CPU=1`, so each is a single process handling **100 % of traffic** —
ED fans every message out to 34 rule subjects, and TADProc performs the second
fan-in barrier plus the awaited Postgres insert of the verdict. The host still had
35 % idle, so the machine was never the constraint; these per-service caps were.

`MAX_CPU=4` is deliberately modest rather than 8: ED at ~77 % of one core needs
roughly 3× headroom to reach 90 txn/s, and over-forking 44 containers on 16 cores
trades one bottleneck for scheduler contention.

**Why more workers is safe:** each forked worker joins the same NATS queue group
(the group name *is* `FUNCTION_NAME`), so messages are load-balanced across
workers, not duplicated. Both barriers keep their state in Valkey rather than
process memory, precisely so any worker can handle any transaction.

**Expected effect:** the knee moves right of wherever item-02 leaves it. Round-trip
p50 should stay flat — per-transaction work is unchanged; only queueing should drop.
