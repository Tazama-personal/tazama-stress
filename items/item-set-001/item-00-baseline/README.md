# item-00 — Baseline

**Change applied:** none by us. This is the reference every later item is measured against.

## ⚠ The environment was upgraded before this baseline was taken

Between the initial investigation and this measurement, the infrastructure was
resized and Postgres was retuned (not by this exercise). Recorded here so no
later comparison is misread:

| | Initial investigation | This baseline |
|---|---|---|
| `.32` core | 8 vCPU / 19.5 GB | **16 vCPU / 32 GB** |
| `.34` postgres | 8 vCPU / 15.8 GB | **16 vCPU / 32 GB** |
| `max_connections` | 100 | **200** |
| `shared_buffers` | 128 MB | **4 GB** |
| `work_mem` | 4 MB | **8 MB** |
| `MAX_CPU` | 1 everywhere | **2 on TMS + TP**, 1 elsewhere |
| `APM_ACTIVE` | true everywhere | **false on TMS + 33 rules**, still true on ED/TP/TADP/EF/admin |

Still unchanged and still available as optimizations: NATS `-DVV`,
`NODE_ENV=dev`, `LOCAL_CACHE_ENABLED=false` on TMS/ED/TP/TADP/EF,
`MAX_CPU=1` on ED/TADP, no PgBouncer.

## Measurement

Two runs are kept:

- **`evidence/` + `metrics.json` — open-loop rate sweep (primary).** Holds a
  fixed arrival rate, drains, then measures the round trip. This is the only
  method that can answer "what rate sustains <200 ms", because a closed-loop
  driver always pushes the system into overload.
- **`evidence-ramp-closedloop/` + `metrics-ramp-closedloop.json` — Newman
  concurrency ramp (secondary).** Useful for showing the ingest-vs-reality
  divergence, not for finding a sustainable rate.

**Round trip** = `evaluation.written_at − raw_history.pacs002.ingest_at`, i.e.
TMS persisted the pacs.002 → TADProc persisted the verdict. Both stamps come
from the same PostgreSQL clock, so the figure is immune to host clock skew.
Instrumentation added (additive, non-breaking — app inserts name their columns):

```sql
ALTER TABLE raw_history.pacs002 ADD COLUMN ingest_at  timestamptz DEFAULT clock_timestamp();
ALTER TABLE raw_history.pacs008 ADD COLUMN ingest_at  timestamptz DEFAULT clock_timestamp();
ALTER TABLE evaluation         ADD COLUMN written_at timestamptz DEFAULT clock_timestamp();
```
