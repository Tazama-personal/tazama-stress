# item-05 — Re-apply ED/TADP worker scaling, now that the rules are fixed

**Change applied:** `MAX_CPU` **1 → 4** on `event-director` and `event-adjudicator`
(TADProc) — the same change as item-03, retried now that item-04 removed the
unindexed rule scans.

**Why retry:** item-03 appeared to be a regression, but a bisect showed worker count
was not the cause — accumulated data and the full-table scans in rules 074/075 were
(see `item-03-ed-tadp-workers/RESULT.md`). With item-04's indexes in place, rule cost
collapsed and the bottleneck moved. CPU sampled at a sustained 24 txn/s with the rules
fixed and ED/TADP back at 1 worker:

```
275.72% tazama-tp-1   86.28% tazama-ed-1   34.41% tazama-tadp-1   22.98% tms   20.72% valkey
295.65% tazama-tp-1   76.32% tazama-ed-1   14.39% tazama-tadp-1   19.92% tms   17.57% valkey
host idle = 48 %
```

Reading against each service's cap (`MAX_CPU × 100 %`):

| service | observed | cap | verdict |
|---|---|---|---|
| tp | 236–296 % | 800 % | headroom — item-01 still holding |
| **ed** | **66–86 %** | **100 %** | **at its single-worker ceiling** |
| tadp | 14–42 % | 100 % | next in line |

The host is 48 % idle, so the machine is not the limit — Event Director's one worker
is. ED fans every message out to 34 rule subjects, so it touches 100 % of traffic.

**This is the same change as item-03, but with a different bottleneck underneath it.**
That is precisely why one change per item plus a re-measure matters: item-03's verdict
was an artifact, and re-testing after item-04 is the only way to get the real answer.
