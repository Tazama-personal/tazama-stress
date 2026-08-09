# item-00 — does one stack reproduce the certified 26 txn/s on the new topology?

**Gate:** p99 round trip < 200 ms, completion >= 99.9 %, 90-second stages.

This is the step that decides whether anything downstream is worth measuring. If a
single stack does not reproduce the inherited 26 txn/s in isolation, adding hosts
cannot fix it and the difference has to be found first.

## What changed from the certified baseline

The inherited number was 26 txn/s, p99 154.8 ms, 100 % completion, on ONE 16-core
host with all four databases on a single 16-core host (`.34`, which is no longer
ours). Everything below is different, so this is a re-certification and not a
continuation:

| | certified baseline | item-00 |
|---|---|---|
| pipeline host | `.32`, 16 cores, cgroup v2 | **`.20`, 26 cores, cgroup v1** |
| databases | all four on `.34` | **`raw_history` on `.32`; `configuration`, `event_history`, `evaluation` on `.38`** |
| connection path | direct, pool bound 4 via in-container shim | **PgBouncer, transaction mode** |
| pg pool bound | in-container shim, erased by any recreate | **baked into the image** (TP/TADProc); PgBouncer absorbs it for the 33 rules |
| prepared statements | on, in-container shim | **off** — incompatible with transaction pooling, and measured as worth 43 % Postgres CPU but 0 latency |
| `typologyResults` proto | patched into running containers | **baked into the image** |
| TP replicas | 1 | 1 (swept in item-01) |
| sysctl | `somaxconn` 2048, syn backlog 256 | **65535 / 65535 across the whole rig** |

## Why the numbers are comparable at all

Only because the dataset was rebuilt to the same shape first: ~568 k pacs002 and
~568 k pacs008, random accounts, driven through the real ingestion path so every
generated column, foreign key and document shape matches what the services write.
On an empty database the history-scanning rules find nothing and the whole system
measures faster while being a different system.

`HOT_ACCOUNTS=50` on the measurement run, none on the fill — the same split the
certified baseline used.

## Evidence

`evidence/` holds, per rate: msgIds (aggregate and per stack), `ingest_at.csv` from
`.32`, `written_at.csv` from `.38`, per-rule `prcgTm`, and cgroup CPU/memory
snapshots from the stack host and both database hosts.

## Known deviation in the rebuilt dataset — account reuse

The rebuilt history matches the certified `transaction` ratio exactly but has twice
as many accounts, each with about half the history:

| table | certified / pacs002 | rebuilt / pacs002 |
|---|---:|---:|
| `transaction` | 2.001 | **2.000** |
| `account` | 1.007 | **2.000** |
| `account_holder` | 1.007 | **2.000** |
| `entity` | 1.007 | **2.000** |

Cause: with fully random accounts every transaction mints two brand-new accounts, so
161,819 transactions produced 323,560 unique accounts — essentially no reuse. The
certified dataset had 571,933 accounts across 568,026 transactions, so each account
appeared in roughly two transactions.

Not corrected, deliberately. The measurement runs use `HOT_ACCOUNTS=50`, which mints
a fresh pool per run, so the accounts whose history the rules actually scan build
their depth *within* the run in both the certified and the rebuilt case. The filled
volume exists for table size, index depth and planner statistics, and on those this
dataset is if anything harsher: twice the rows in `account`, `account_holder` and
`entity`, hence deeper indexes on exactly the tables the history rules join.

Where it would matter: any conclusion about the unbounded-history rules (054, 063,
021/027). Those are already known to be unmeasurable on this rig at either shape —
0.6 ms over 25 rows here against ~97 ms over 141 M rows on production-scale data — so
this deviation does not change what can be concluded about them.
