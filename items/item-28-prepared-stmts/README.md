# item-28 — named prepared statements via a `pg` autoname shim (INCONCLUSIVE)

**Verdict: inconclusive. Not a negative result. Must be re-run.**

`metrics.json` reports 0 qualified txn/s and 28.7 % overall completion, with **zero**
transactions evaluated at any of 84, 90 or 96 txn/s. That looks like a catastrophic
regression. It is not attributable to the change.

The evidence shows the environment was not the certified one:

| evidence | value | what it means |
|---|---|---|
| `evidence/errors.txt` | `tazama-tp-1 too_many_clients=201`, `ed=8`, `tadp=1` | Postgres refused connections. `max_connections` was no longer at 600. |
| `evidence/state.txt` | `pacs002_rows_before=3000` | The database had been reset. The certified 84 was measured at 261–277 k rows. |
| `evidence/config.txt` | empty | The config snapshot itself failed, so the state under test was never captured. |

A run that cannot connect to its database, on a dataset 87× smaller than the one the
baseline was measured on, with no configuration snapshot, measures the environment and
not the patch.

## What to do instead

Re-run it as **iteration 2** of the session-3 plan (`items/ROADMAP.md`), after:

1. the rig is restored to the `item-27` configuration and verified with the check in
   `CONTINUE.md` §3,
2. an anchor sweep at 84 txn/s reproduces the certified number at the current data
   volume,
3. iteration 1 (`LOCAL_CACHE_ENABLED` on the rule tier) has landed — it removes 33
   configuration queries per transaction outright, which changes how much planning cost
   is left for prepared statements to reclaim.

The underlying measurement that motivates the change is unaffected by this run and still
stands: planning an unnamed rule query costs 1.63–1.84 ms against ~1.3 ms to execute it,
falling to 0.15–0.20 ms when the plan is cached.

Raw evidence retained in `evidence/`.
