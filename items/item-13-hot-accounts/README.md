# item-13 — Realistic per-account history: the number that actually matters

**Change applied:** none to the system. This changes the *workload* — payloads generated
with `--hot-accounts 50`, so 50 debtor/creditor pairs are reused instead of a fresh random
account per transaction.

## Why this run exists

Every measurement up to item-12 used **fresh random accounts**, and a check revealed what
that meant:

```
txns_per_account | accounts
               1 |  192365
               2 |      91
               3 |     100
```

**192 365 accounts had exactly one transaction each.** Tazama's rules are dominated by
*per-account history* queries, so with one row per account they had essentially nothing to
scan. Every "qualified rate" from items 00–12 was measured on a workload that skipped the
platform's main cost.

## Result — the earlier numbers were optimistic by ~30×

| rate | completion | RT mean | vs random accounts |
|---|---|---|---|
| 12/s | 100 % | **1 147.0 ms** | 36.3 ms → **32× worse** |
| 24/s | 100 % | 18 194.4 ms | 34.9 ms |
| 36/s | 100 % | 35 798.3 ms | — |
| 48/s | 100 % | 62 982.9 ms | — |
| 60/s | **32.8 %** | 77 696.2 ms | — |

**Max TPS meeting the SLA: 0.** Even 12 txn/s missed it. Overall completion 77.6 %, with
**1 178 leaked Valkey fan-in sets**. Accounts now hold up to **109 transactions** each.

Typology p95 stayed at **3.1–3.7 ms** throughout, so this is emphatically *not* TP — the
cost is in the rules.

## Which rule

| rule | avg | p95 |
|---|---|---|
| **007** | **1 942.3 ms** | **4 045.3 ms** |
| 048, 021, 006, 018, 074, 020, 054, 063, 026 | 10.3–12.1 ms | 15.9–18.9 ms |

rule-007 is **160× the next rule** and roughly **94 % of all rule CPU**. Fixed in item-14.

## Takeaway

A synthetic generator that mints a new account per transaction will hide the dominant cost
of this platform entirely. **Any Tazama capacity number quoted without per-account history
is meaningless.** This should be the default workload from now on.
