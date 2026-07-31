# Tazama load generator (Newman)

Rate-ramping harness for `pacs.008` / `pacs.002` throughput testing, with DB-side
reconciliation. See [`../docs/performance-test-plan.md`](../docs/performance-test-plan.md)
for the method and [`../docs/tazama-knowledgebase.md`](../docs/tazama-knowledgebase.md)
for why it is built this way.

## Why not just run the official collection?

`postman/Newman/Newman - 3.1. …Full-Service Test` is a **functional** test. Three things
make it unusable as a load driver:

1. **Its final assertion is a race.** It `GET`s the evaluation immediately after posting
   `pacs.002`. Verified: that returns `204 No Content`, then the same msgId returns `200 OK`
   moments later with `status: NALT` in the database. The collection reports a `JSONError`
   for a transaction that succeeded perfectly.
2. **It builds both messages per iteration** via a 2 982-line pre-request script — load
   generator CPU inside the timed loop.
3. **Newman is single-process and closed-loop** — no concurrency, no rate control.

This harness keeps the official collection's *payload fidelity* (it calls Tazama's own
`utils` library) and drops everything else.

## Setup

```bash
npm install                       # newman + uuid + lodash
cp <your env> env-stress.json     # or edit the URLs below
```

`env-stress.json` is the standard Tazama Postman environment with these overridden:

```
tazamaTMSUrl    http://10.10.80.32:5000
tazamaAdminUrl  http://10.10.80.32:5100
hasuraUrl       http://10.10.80.32:6100
postgresUrl     10.10.80.34:15432
```

> **Run this on `10.10.80.34`, not a workstation.** RTT is 0.43 ms vs 14.8 ms ±14.6 ms.
> That jitter alone exceeds the entire Event Director stage. `.34` has node v22 and `jq`;
> install `bc`. **Never generate load on `.32`** — that is the system under test.

## Usage

```bash
# 1. Pre-generate payloads (400 pairs takes ~0.1 s)
node generate-payloads.js 6000 payloads.json

# 1b. …or with a reused account pool, so history-scanning rules
#     actually scan history. Expect a LOWER knee — this is the realistic case.
node generate-payloads.js 6000 payloads-hot.json --hot-accounts 50

# 2. Start the metrics sampler in a second terminal, BEFORE the ramp
SSHPASS='…' ./collect-metrics.sh metrics.csv

# 3. Run the ramp
ENVFILE=env-stress.json PAYLOADS=payloads.json \
  STAGES="1 2 4 6 8 12 16 24 32" ITER_PER_WORKER=60 COOLDOWN=45 \
  ./run-ramp.sh

# 4. Reconcile against the database — this is the number that matters
SSHPASS='…' ./analyze.sh runs/<stamp>
```

## Files

| File | Role |
|---|---|
| `generate-payloads.js` | Loads Tazama's own `Tazama-Postman-Global-Pre-Request.js` in a stubbed `pm` sandbox and calls `createTransactionSetInMemory()`. Payloads are therefore **byte-identical** to the official collection's. |
| `tazama-load.postman_collection.json` | Two POSTs, bodies from `--iteration-data`. **Zero** pre-request scripts. |
| `run-ramp.sh` | Warm-up, then concurrency stages. Launches W parallel Newman processes over **disjoint** payload slices; records achieved TPS, ingest percentiles, and an exact msgId manifest per stage. |
| `analyze.sh` | Joins each stage's msgId manifest against the `evaluation` DB → per-stage end-to-end latency **and completion ratio**. |
| `collect-metrics.sh` | Samples `pg_stat_activity`, Valkey key count, host load/CPU idle, and per-container CPU for the four singletons, every 5 s. |

## Design notes

- **Disjoint slices per worker.** Duplicate MsgIds collide with
  `unique_msgid_evaluation UNIQUE (messageid, tenantid)` and are silently dropped —
  which would fake loss.
- **Attribution by msgId, not time window.** The async pipeline drains across stage
  boundaries, so time-window joins mis-assign stragglers. `analyze.sh` `COPY`s the stage's
  msgIds into a temp table and joins on identity.
- **Warm-up transaction.** Event Director has a variable-shadowing bug: the first
  transaction per `(tenant, txTp)` after a cold start or cache eviction dispatches zero
  rules. `run-ramp.sh` burns one so it is not counted as loss.
- **Ramps concurrency, not arrival rate.** Newman is closed-loop. This locates a knee but
  masks post-knee behaviour. For open-loop verification, drive the same
  `payloads.json` with `k6` or `vegeta`.

## Reading the output

`analyze.sh` prints both lenses side by side:

```
WORKERS  TPS   SUBMITTED EVALUATED LOSS%  ING_p95  DP_p95  TYP_p50  TYP_p95  TADP_p95
1        4.5   15        15        0.0    313      7.0     8.9      22.1     12.8
4        13.5  60        0         100.0  272      ?       ?        ?        ?
```

`ING_p95` is the **synchronous HTTP response** — what Newman sees.
`LOSS%` is the truth. They diverge hard past the knee: in the calibration run every
HTTP response was `200 OK` under 300 ms while **82 % of transactions never produced a
decision**. Trust `LOSS%`.

When `LOSS% > 0`, check Valkey to attribute the tier:

```bash
# card=34 + ttl=-1  -> all rules finished, TP failed to publish
# card<34           -> rule-tier loss or NATS drop
# EA_* accumulating -> TADProc-side fan-in failure
docker exec tazama-valkey-1 valkey-cli --scan --count 500 | head
docker exec tazama-valkey-1 valkey-cli SCARD '<key>'
```
