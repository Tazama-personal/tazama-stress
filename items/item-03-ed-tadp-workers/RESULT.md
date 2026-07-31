# item-03 result: NEGATIVE — and the measurement was confounded

**Measured:** qualified rate 30 → **8 txn/s**; `too many clients` errors 73 → 522.

**But the change was not the cause.** Two follow-up experiments established this:

### 1. Bisect — reverting ED/TADP did not restore performance

With `MAX_CPU` put back to 1 on both ED and TADP (TP left at 8):

| rate | RT p95 with ed/tadp=4 | RT p95 after revert to 1 | item-02 reference |
|---|---|---|---|
| 24/s | 569 ms | **468 ms** | 96 ms |
| 30/s | 2 251 ms | **34 046 ms** | 142 ms |

Reverting did not help — at 30 txn/s it was worse. So worker count was not the driver.

### 2. Duplication ruled out via NATS monitoring (newly available from item-02)

| metric | value |
|---|---|
| messages published per transaction | **74.2** (expected ~70) |
| delivery ÷ publish ratio | **1.00** |
| slow consumers | **0** |

Queue groups are sharding correctly; forked workers are not duplicating work.

### 3. Connections were not exhausted at that rate either

At a sustained 30 txn/s: **88 of 200** connections, 5–9 active, 68–75 idle. The 522
`too many clients` errors came from the collapsed 36–48 txn/s rates, not from 30.

### The real cause: accumulated test data

Rule cost tripled as the suite ran — see `item-04-jsonb-index/README.md`. Rules 074
and 075 do a full sequential scan of `pacs008` once per transaction, so every test I
ran made the next test slower. item-00 measured at ~3 000 rows; item-03 measured at
~16 700.

**Conclusion:** item-03's apparent regression is a data-volume artifact, not an effect
of ED/TADP worker count. ED/TADP were left at `MAX_CPU=1`. Whether more workers help
is **untested** — it must be re-run at a controlled data volume after item-04.

### Methodology consequence

Sequential items are only comparable if data volume is held constant. From item-04
onward, either fix the row count before each run or record it and treat cross-item
deltas as indicative. This is now the single largest threat to validity in the
exercise, and it was only detectable because Tazama stamps per-rule timings into
every evaluation document.
