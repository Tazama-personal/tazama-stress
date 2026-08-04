# item-17 — Certification: 3 × 45 s repeats at fixed rates

**Change applied:** none. This is the certification run that the whole exercise needed —
three independent repeats at 48 / 60 / 72 txn/s on the realistic (`HOT_ACCOUNTS=50`)
workload, `DUR=45` instead of 30, worst case taken.

## Result — 48 txn/s, unanimous

| rate | run 1 | run 2 | run 3 | completion | verdict |
|---|---|---|---|---|---|
| **48/s** | **115.6** ✓ | **84.1** ✓ | **180.0** ✓ | 100 % | **passes 3 of 3** |
| 60/s | 284.4 ✗ | 2 487.2 ✗ | 6 151.2 ✗ | 100 % | fails 3 of 3 |
| 72/s | 19 734 ✗ | 18 359 ✗ | 22 914 ✗ | 100 % | fails 3 of 3 |

(round-trip mean, ms. 8 100 transactions per run, 24 300 total, **100 % completion
throughout** — no loss at any rate.)

## This corrects the headline

**Certified figure: 48 txn/s.** The previously reported 60 came from a single 30-second
sample and does not survive repetition — at 45 s it failed all three times, by margins of
1.4×, 12× and 31×.

This is exactly the trap flagged in item-11 and repeated in every subsequent caveat: near the
knee the system is bimodal, and a short sample can catch it in the good mode. Lengthening the
sample from 30 s to 45 s was enough to break it, which means **even 45 s may be optimistic**
— a 5-minute soak could plausibly pull it lower again.

Note the variance at the *passing* rate too: 84–180 ms across three runs at the same 48 txn/s.
The knee sits between 48 and 60, and 48 has roughly a 2× latency margin inside the SLA.

## Recommended quote

> **48 transactions/second**, with an average TMS→TADProc round trip of 84–180 ms and 100 %
> completion, on 16 vCPU / 31 GiB per host with realistic per-account transaction history.

Add margin for production: this was measured with 50 hot accounts at ~109 transactions each.
Real portfolios have deeper history, and rule cost is history-sensitive.
