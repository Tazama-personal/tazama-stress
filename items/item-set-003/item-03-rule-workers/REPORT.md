# item-03-rule-workers — rules MAX_CPU 1 -> 4 (4 workers per rule container)

## Verdict: **ROLL BACK** — measurably worse

Changed: rules MAX_CPU 1 -> 4 (4 workers per rule container)

Compared against: `item-02-highrate`


## Latency and completion

| rate | actual | n | completion | mean | p95 | p99 | max |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 50 | 49.9 | 4500 | 100.0% | 48.3 | 67.5 | 263.1 | 472.9 |
| 65 | 64.9 | 5850 | 100.0% | 64.6 | 251.1 | 276.0 | 667.0 |

## Change vs baseline (negative = better)

| rate | metric | baseline | this run | change |
|---:|---|---:|---:|---:|
| 50 | mean | 43.1 | 48.3 | +12.1% |
| 50 | p95 | 51.9 | 67.5 | +30.1% |
| 50 | p99 | 260.4 | 263.1 | +1.0% |
| 65 | mean | 53.5 | 64.6 | +20.7% |
| 65 | p95 | 85.2 | 251.1 | +194.7% |
| 65 | p99 | 263.8 | 276.0 | +4.6% |

## Tail shape — fixed stall or queueing?

A fixed-duration stall and a raised baseline give the same p99 and need opposite fixes. Bimodal (empty gap between a fast band and a slow band) means a constant penalty; a continuum means queueing.

| rate | median | slow % | penalty min/p50/max | dead zone % | shape |
|---:|---:|---:|---|---:|---|
| 50 | 39.8 | 3.07% | 104/220/433 ms | 1.0% | CONTINUUM (queueing) |
| 65 | 48.6 | 6.43% | 101/212/618 ms | 2.39% | CONTINUUM (queueing) |

## Per-service CPU and memory


### rate 50 txn/s

**core** — host busy 2.6%, host disk 83.15 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 5.06 | 88.6% | 7004.4 | 7043.7 |
| tazamadb-pgbouncer-1 | 0.65 | 11.4% | 2.5 | 13.4 |
| **total** | **5.71** | | | |
**core3** — host busy 20.8%, host disk 116.22 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 26.31 | 94.1% | 5170.7 | 5829.4 |
| tazamadb-pgbouncer-1 | 1.66 | 5.9% | 8.5 | 15.6 |
| **total** | **27.97** | | | |
**core4** — host busy 38.6%, host disk 13.45 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazama-tp-1 | 48.06 | 27.3% | 844.3 | 1000.9 |
| tazama-tadp-1 | 14.76 | 8.4% | 363.4 | 373.8 |
| tazama-ed-1 | 12.46 | 7.1% | 395.5 | 417.3 |
| tazama-nats-1 | 7.68 | 4.4% | 48.8 | 58.3 |
| tazama-tms-1 | 5.06 | 2.9% | 229.2 | 243.7 |
| tazama-valkey-1 | 3.37 | 1.9% | 87.6 | 206.5 |
| tazama-ef-1 | 1.39 | 0.8% | 58.8 | 83.8 |
| tazama-postgres-1 | 0.12 | 0.1% | 1.8 | 12.8 |
| tazama-admin-service-1 | 0.00 | 0.0% | 40.0 | 77.8 |
| **33 rules combined** | 83.03 | 47.2% | 7702 | 8704 |
| **total** | **175.93** | | | |

NATS per transaction: 84.6 msgs in, 84.6 out, 531.2 kB in, 531.2 kB out


### rate 65 txn/s

**core** — host busy 4.5%, host disk 107.18 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 8.16 | 92.7% | 7053.0 | 7059.2 |
| tazamadb-pgbouncer-1 | 0.64 | 7.3% | 2.5 | 13.4 |
| **total** | **8.80** | | | |
**core3** — host busy 37.0%, host disk 150.07 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazamadb-postgres-1 | 38.89 | 95.9% | 5464.5 | 5829.4 |
| tazamadb-pgbouncer-1 | 1.67 | 4.1% | 8.6 | 15.6 |
| **total** | **40.56** | | | |
**core4** — host busy 44.9%, host disk 12.84 kB written/txn

| container | CPU-ms/txn | share | mem MB | peak MB |
|---|---:|---:|---:|---:|
| tazama-tp-1 | 46.89 | 30.1% | 856.2 | 1000.9 |
| tazama-tadp-1 | 14.68 | 9.4% | 370.3 | 373.8 |
| tazama-ed-1 | 12.29 | 7.9% | 394.2 | 417.3 |
| tazama-nats-1 | 7.24 | 4.7% | 51.8 | 58.3 |
| tazama-tms-1 | 4.31 | 2.8% | 225.4 | 243.7 |
| tazama-valkey-1 | 3.17 | 2.0% | 89.8 | 206.5 |
| tazama-ef-1 | 1.36 | 0.9% | 61.4 | 83.8 |
| tazama-postgres-1 | 0.09 | 0.1% | 1.7 | 12.8 |
| tazama-admin-service-1 | 0.00 | 0.0% | 40.0 | 77.8 |
| **33 rules combined** | 65.50 | 42.1% | 7192 | 8704 |
| **total** | **155.53** | | | |

NATS per transaction: 83.0 msgs in, 83.0 out, 528.6 kB in, 528.6 kB out


## Pipeline stages (p95, ms)

| rate | dataprep | event-director | typology | tadp | sum | mean RT | unattributed |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 50 | 8.9 | 1.1 | 0.7 | 8.7 | 19.4 | 48.3 | 28.9 (60%) |
| 65 | 10.5 | 1.2 | 1.1 | 12.4 | 25.2 | 64.6 | 39.4 (61%) |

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

