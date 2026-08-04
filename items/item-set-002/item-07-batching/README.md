# item-07 — batch TP's typology sends into one message (KEPT)

**Verdict: kept.** Messages per transaction 101 → 84.9, total core CPU −12 %,
and at 30 txn/s p99 fell from 2825 ms to 358 ms.

## The change

TP emitted one NATS message per completed typology — up to 31 per transaction on
the production map — each re-sending the transaction, the network map and the
DataCache. The last arriving rule completes most typologies at once, so they can
travel together. TADProc iterates the batch through the same per-typology path,
leaving its Valkey accumulation and completeness check untouched.

`typology-processor` `e827b8e`, `event-adjudicator` `220d658`,
`frms-coe-lib` `1af88c6` (the protobuf field).

## The failure that came first, and why it matters

The first deployment produced **zero verdicts and 1,182 TADProc errors**:
`TypeError: Cannot read properties of undefined (reading 'cfg')`.

`Full.proto` declared `Typologyresult typologyResult = 12` — **singular**.
Protobuf **silently drops fields absent from the schema**, so the array encoded to
nothing, TADProc read `undefined`, wrapped it as `[undefined]` and threw on every
message. The sender looked correct and all 35 of its unit tests passed, because
**nothing in either suite crosses the wire** — the object is handed over in
process.

Fix: `repeated Typologyresult typologyResults = 17`, alongside the existing
singular field so both shapes stay valid and the services deploy independently.

Two lessons:

- **A schema-mismatched field fails silently at the sender and loudly at the
  receiver.** Neither service's tests can catch it.
- **The correctness gate caught it in one run.** 40 transactions must each produce
  a verdict with 31 typologies before any performance number is taken. An earlier
  TP change looked like a 28 % win for hours while dropping half the verdicts.

## Result

Control is `item-06-p99-ceiling`, same dataset, same rates, 90 s stages.

| | 18/s | 24/s | 30/s |
|---|---|---|---|
| messages/txn | 101 → **84.9** | 101 → **84.4** | 101 → **83.6** |
| p99 | 107.7 → 170.8 | **419.3 → 209.8** | **2825.3 → 358.2** |
| mean | 59.4 → 57.9 | **91.8 → 69.0** | **187.1 → 90.3** |
| TP CPU-ms/txn | 122.8 → 110.4 | 119.7 → **98.6** | 106.1 → **93.2** |
| TADProc CPU-ms/txn | 37.9 → **31.8** | 39.5 → **30.7** | 35.8 → **30.4** |
| total core CPU-ms/txn | 322 → 292 | **322 → 282** | 294 → 274 |

100 % completion at every rate, zero fan-in leaks.

**Qualified stays 18 txn/s** because 24 measured p99 209.8 ms against the 200 ms
gate — 5 % over, which is inside the run-to-run variance measured for p99, so it
is being repeated rather than called either way.

## Note for whoever deploys this

The protobuf field is currently patched into the running containers, because both
services install `@tazama-lf/frms-coe-lib` from npm. It survives `docker restart`
and is **wiped by `docker compose up -d`**, exactly like the pg pool shim.
Publishing `frms-coe-lib` `feat/performance` and rebuilding both services is what
makes it durable.
