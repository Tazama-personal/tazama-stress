# item-04-quickack — TCP quickack on the .20<->.32 / .20<->.38 routes

## Verdict: **ROLL BACK** — measurably worse

Changed: TCP quickack on the .20<->.32 / .20<->.38 routes

Compared against: `item-02-highrate`


Dataset at this run: **666,790 pacs002 rows**
 (baseline ran at 645,850, **+3.2%**)


> **Dataset drift +3.2% — this is NOT a controlled comparison.** Every sweep writes its own transactions into the history the rules read, so row count moves between runs. Treat the deltas below as indicative and confirm against a control run at the current dataset before keeping or rolling back on them.


## Latency and completion

| rate | actual | n | completion | mean | p95 | p99 | max |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 50 | 49.9 | 4500 | 100.0% | 47.6 | 79.5 | 263.1 | 1072.7 |
| 65 | 64.9 | 5850 | 100.0% | 56.5 | 243.2 | 262.4 | 658.4 |

## Change vs baseline (negative = better)

| rate | metric | baseline | this run | change |
|---:|---|---:|---:|---:|
| 50 | mean | 43.1 | 47.6 | +10.4% |
| 50 | p95 | 51.9 | 79.5 | +53.2% |
| 50 | p99 | 260.4 | 263.1 | +1.0% |
| 65 | mean | 53.5 | 56.5 | +5.6% |
| 65 | p95 | 85.2 | 243.2 | +185.4% |
| 65 | p99 | 263.8 | 262.4 | -0.5% |

## Tail shape — fixed stall or queueing?

A fixed-duration stall and a raised baseline give the same p99 and need opposite fixes. Bimodal (empty gap between a fast band and a slow band) means a constant penalty; a continuum means queueing.

| rate | median | slow % | penalty min/p50/max | dead zone % | shape |
|---:|---:|---:|---|---:|---|
| 50 | 37.9 | 3.42% | 104/221/1035 ms | 1.67% | CONTINUUM (queueing) |
| 65 | 43.9 | 5.09% | 105/214/615 ms | 0.85% | BIMODAL (fixed stall) |

## Per-service CPU and memory


### rate 50 txn/s

**core** — host busy 2.7%, host disk 63.42 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 5.50 | 89.4% | 7091.5 | 7162.9 |
| tazamadb-pgbouncer-1 | 0.65 | 10.6% | 2.5 | 13.5 |
| **total** | **6.15** | | | |
**core3** — host busy 20.6%, host disk 106.39 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 26.22 | 94.2% | 5416.9 | 5829.4 |
| tazamadb-pgbouncer-1 | 1.61 | 5.8% | 8.4 | 15.6 |
| **total** | **27.83** | | | |
**core4** — host busy 33.1%, host disk 13.55 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazama-tp-1 | 46.83 | 31.6% | 848.9 | 1000.9 |
| tazama-tadp-1 | 14.52 | 9.8% | 364.7 | 373.8 |
| tazama-ed-1 | 11.76 | 7.9% | 400.2 | 417.3 |
| tazama-nats-1 | 7.70 | 5.2% | 40.5 | 58.3 |
| tazama-tms-1 | 4.11 | 2.8% | 225.7 | 243.7 |
| tazama-valkey-1 | 3.34 | 2.3% | 87.9 | 206.5 |
| tazama-ef-1 | 1.38 | 0.9% | 58.0 | 83.8 |
| tazama-postgres-1 | 0.12 | 0.1% | 1.7 | 12.8 |
| tazama-admin-service-1 | 0.00 | 0.0% | 40.0 | 77.8 |
| **33 rules combined** | 58.40 | 39.4% | 1889 | 1949 |
| **total** | **148.16** | | | |

NATS per transaction: 85.0 msgs in, 85.0 out, 531.8 kB in, 531.8 kB out


### rate 65 txn/s

**core** — host busy 4.4%, host disk 115.77 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 8.19 | 93.1% | 7140.7 | 7162.9 |
| tazamadb-pgbouncer-1 | 0.61 | 6.9% | 2.5 | 13.5 |
| **total** | **8.80** | | | |
**core3** — host busy 36.7%, host disk 168.41 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 38.81 | 96.0% | 5636.4 | 5829.4 |
| tazamadb-pgbouncer-1 | 1.62 | 4.0% | 8.4 | 15.6 |
| **total** | **40.43** | | | |
**core4** — host busy 40.1%, host disk 12.58 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazama-tp-1 | 45.67 | 33.5% | 848.0 | 1000.9 |
| tazama-tadp-1 | 14.52 | 10.7% | 368.2 | 373.8 |
| tazama-ed-1 | 11.78 | 8.7% | 383.6 | 417.3 |
| tazama-nats-1 | 7.36 | 5.4% | 41.2 | 58.3 |
| tazama-tms-1 | 4.17 | 3.1% | 226.0 | 243.7 |
| tazama-valkey-1 | 3.20 | 2.4% | 90.3 | 206.5 |
| tazama-ef-1 | 1.35 | 1.0% | 58.2 | 83.8 |
| tazama-postgres-1 | 0.09 | 0.1% | 1.7 | 12.8 |
| tazama-admin-service-1 | 0.00 | 0.0% | 40.0 | 77.8 |
| **33 rules combined** | 48.01 | 35.3% | 1899 | 1985 |
| **total** | **136.15** | | | |

NATS per transaction: 83.3 msgs in, 83.3 out, 529.1 kB in, 529.1 kB out


## Pipeline stages (p95, ms)

| rate | dataprep | event-director | typology | tadp | sum | mean RT | unattributed |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 50 | 8.8 | 1.1 | 0.7 | 7.5 | 18.1 | 47.6 | 29.5 (62%) |
| 65 | 9.5 | 1.1 | 0.7 | 9.5 | 20.8 | 56.5 | 35.7 (63%) |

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

