# item-05-control — CONTROL: no change, verifies baseline reproduces at the current dataset

## Verdict: **NEUTRAL** — no effect beyond run-to-run noise; roll back to keep the config simple

Changed: CONTROL: no change, verifies baseline reproduces at the current dataset

Compared against: `item-02-highrate`


Dataset at this run: **677,260 pacs002 rows**
 (baseline ran at 645,850, **+4.9%**)


> **Dataset drift +4.9% — this is NOT a controlled comparison.** Every sweep writes its own transactions into the history the rules read, so row count moves between runs. Treat the deltas below as indicative and confirm against a control run at the current dataset before keeping or rolling back on them.


## Latency and completion

| rate | actual | n | completion | mean | p95 | p99 | max |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 50 | 49.9 | 4500 | 100.0% | 44.9 | 55.9 | 262.1 | 294.5 |
| 65 | 64.8 | 5850 | 100.0% | 53.4 | 81.2 | 263.0 | 472.1 |

## Change vs baseline (negative = better)

| rate | metric | baseline | this run | change |
|---:|---|---:|---:|---:|
| 50 | mean | 43.1 | 44.9 | +4.2% |
| 50 | p95 | 51.9 | 55.9 | +7.7% |
| 50 | p99 | 260.4 | 262.1 | +0.7% |
| 65 | mean | 53.5 | 53.4 | -0.2% |
| 65 | p95 | 85.2 | 81.2 | -4.7% |
| 65 | p99 | 263.8 | 263.0 | -0.3% |

## Tail shape — fixed stall or queueing?

A fixed-duration stall and a raised baseline give the same p99 and need opposite fixes. Bimodal (empty gap between a fast band and a slow band) means a constant penalty; a continuum means queueing.

| rate | median | slow % | penalty min/p50/max | dead zone % | shape |
|---:|---:|---:|---|---:|---|
| 50 | 37.3 | 2.84% | 201/222/257 ms | 0.62% | BIMODAL (fixed stall) |
| 65 | 43.4 | 3.74% | 100/214/429 ms | 1.09% | CONTINUUM (queueing) |

## Per-service CPU and memory


### rate 50 txn/s

**core** — host busy 2.5%, host disk 65.28 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 4.94 | 88.7% | 7179.1 | 7185.1 |
| tazamadb-pgbouncer-1 | 0.63 | 11.3% | 2.5 | 13.5 |
| **total** | **5.57** | | | |
**core3** — host busy 23.6%, host disk 120.81 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 28.94 | 94.3% | 5444.9 | 5829.4 |
| tazamadb-pgbouncer-1 | 1.76 | 5.7% | 8.3 | 15.6 |
| **total** | **30.70** | | | |
**core4** — host busy 31.2%, host disk 13.28 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazama-tp-1 | 46.53 | 33.9% | 845.4 | 1000.9 |
| tazama-tadp-1 | 14.51 | 10.6% | 366.7 | 373.8 |
| tazama-ed-1 | 12.01 | 8.7% | 384.5 | 417.3 |
| tazama-nats-1 | 7.66 | 5.6% | 40.6 | 58.3 |
| tazama-tms-1 | 4.47 | 3.3% | 225.8 | 243.7 |
| tazama-valkey-1 | 3.36 | 2.4% | 88.2 | 206.5 |
| tazama-ef-1 | 1.36 | 1.0% | 58.0 | 83.8 |
| tazama-postgres-1 | 0.11 | 0.1% | 1.7 | 12.8 |
| tazama-admin-service-1 | 0.00 | 0.0% | 40.0 | 77.8 |
| **33 rules combined** | 47.34 | 34.5% | 1851 | 2010 |
| **total** | **137.35** | | | |

NATS per transaction: 85.0 msgs in, 85.0 out, 531.9 kB in, 531.9 kB out


### rate 65 txn/s

**core** — host busy 5.2%, host disk 68.98 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 9.32 | 91.8% | 7241.8 | 7245.3 |
| tazamadb-pgbouncer-1 | 0.83 | 8.2% | 2.5 | 13.5 |
| **total** | **10.15** | | | |
**core3** — host busy 36.6%, host disk 98.48 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 38.94 | 95.9% | 5593.4 | 5829.4 |
| tazamadb-pgbouncer-1 | 1.65 | 4.1% | 8.4 | 15.6 |
| **total** | **40.59** | | | |
**core4** — host busy 40.2%, host disk 13.12 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazama-tp-1 | 46.03 | 33.5% | 849.5 | 1000.9 |
| tazama-tadp-1 | 14.66 | 10.7% | 369.4 | 373.8 |
| tazama-ed-1 | 11.99 | 8.7% | 384.2 | 417.3 |
| tazama-nats-1 | 7.38 | 5.4% | 40.7 | 58.3 |
| tazama-tms-1 | 4.49 | 3.3% | 227.2 | 243.7 |
| tazama-valkey-1 | 3.25 | 2.4% | 90.6 | 206.5 |
| tazama-ef-1 | 1.37 | 1.0% | 60.3 | 83.8 |
| tazama-postgres-1 | 0.10 | 0.1% | 1.7 | 12.8 |
| tazama-admin-service-1 | 0.00 | 0.0% | 40.0 | 77.8 |
| **33 rules combined** | 47.99 | 35.0% | 1973 | 2065 |
| **total** | **137.26** | | | |

NATS per transaction: 83.5 msgs in, 83.5 out, 529.4 kB in, 529.4 kB out


## Pipeline stages (p95, ms)

| rate | dataprep | event-director | typology | tadp | sum | mean RT | unattributed |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 50 | 8.3 | 1.0 | 0.6 | 6.2 | 16.1 | 44.9 | 28.8 (64%) |
| 65 | 9.6 | 1.2 | 0.8 | 9.4 | 21.0 | 53.4 | 32.4 (61%) |

The unattributed share is message transit plus fan-out queueing: it is not any service's processing, so per-service CPU tuning cannot reach it.


## Charts

### scatter.png
every transaction as a point — separates a fixed stall from a raised baseline

![scatter.png](charts/scatter.png)

### latency.png
round trip vs arrival rate with the gate drawn

![latency.png](charts/latency.png)

### services.png
CPU-ms per transaction per container

![services.png](charts/services.png)

### memory.png
footprint and high-water mark per container

![memory.png](charts/memory.png)

### io.png
block IO per transaction per container

![io.png](charts/io.png)

### rules.png
per-rule prcgTm

![rules.png](charts/rules.png)

### stages.png
pipeline stage p95

![stages.png](charts/stages.png)

