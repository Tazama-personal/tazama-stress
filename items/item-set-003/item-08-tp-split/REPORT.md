# item-08-tp-split — TP moved to its own machine (.20), all other services on .16

## Verdict: **ROLL BACK** — measurably worse

Changed: TP moved to its own machine (.20), all other services on .16

Compared against: `item-06-stackB-host`

Dataset at this run: **720,410 pacs002 rows**
(baseline ran at 687,730, **+4.8%**)

> **Dataset drift +4.8% — this is NOT a controlled comparison.** Every sweep writes its own transactions into the history the rules read, so row count moves between runs. Treat the deltas below as indicative and confirm against a control run at the current dataset before keeping or rolling back on them.

## Latency and completion


| rate | actual |    n | completion | mean |   p95 |   p99 |   max |
| ---: | -----: | ---: | ---------: | ---: | ----: | ----: | ----: |
|   50 |   49.9 | 4500 |     100.0% | 58.0 | 191.4 | 250.0 | 286.9 |
|   65 |   64.9 | 5850 |     100.0% | 82.0 | 244.5 | 380.9 | 922.4 |

## Change vs baseline (negative = better)


| rate | metric | baseline | this run |  change |
| ---: | ------ | -------: | -------: | ------: |
|   50 | mean   |     42.6 |     58.0 |  +36.2% |
|   50 | p95    |     63.5 |    191.4 | +201.4% |
|   50 | p99    |    116.2 |    250.0 | +115.1% |
|   65 | mean   |     50.7 |     82.0 |  +61.7% |
|   65 | p95    |     78.5 |    244.5 | +211.5% |
|   65 | p99    |    137.1 |    380.9 | +177.8% |

## Tail shape — fixed stall or queueing?

A fixed-duration stall and a raised baseline give the same p99 and need opposite fixes. Bimodal (empty gap between a fast band and a slow band) means a constant penalty; a continuum means queueing.


| rate | median | slow % | penalty min/p50/max | dead zone % | shape                |
| ---: | -----: | -----: | ------------------- | ----------: | -------------------- |
|   50 |   42.1 |  8.02% | 100/165/245 ms      |       3.51% | CONTINUUM (queueing) |
|   65 |   47.4 | 15.78% | 100/174/875 ms      |       5.21% | CONTINUUM (queueing) |

## Per-service CPU and memory

### rate 50 txn/s

**core** — host busy 2.6%, host disk 94.92 kB written/txn


| container                                                     | CPU-ms/txn | share | mem MB | peak MB |
| ------------------------------------------------------------- | ---------: | ----: | -----: | ------: |
| tazamadb-postgres-1                                           |       5.27 | 88.6% | 7528.2 |  7558.3 |
| tazamadb-pgbouncer-1                                          |       0.68 | 11.4% |    2.5 |    13.5 |
| **total**                                                     |   **5.95** |       |        |         |
| **core3** — host busy 24.8%, host disk 126.41 kB written/txn |            |       |        |         |


| container                                                   | CPU-ms/txn | share | mem MB | peak MB |
| ----------------------------------------------------------- | ---------: | ----: | -----: | ------: |
| tazamadb-postgres-1                                         |      32.06 | 94.2% | 5299.5 |  5829.4 |
| tazamadb-pgbouncer-1                                        |       1.97 |  5.8% |    8.4 |    15.6 |
| **total**                                                   |  **34.03** |       |        |         |
| **core5** — host busy 27.0%, host disk 4.52 kB written/txn |            |       |        |         |


| container              | CPU-ms/txn | share | mem MB | peak MB |
| ---------------------- | ---------: | ----: | -----: | ------: |
| tazama-tadp-1          |      16.02 | 14.8% |  345.9 |   361.1 |
| tazama-ed-1            |      13.64 | 12.6% |  379.9 |   387.4 |
| tazama-nats-1          |       9.98 |  9.2% |   50.9 |    58.3 |
| tazama-tms-1           |       5.19 |  4.8% |  195.7 |   233.0 |
| tazama-valkey-1        |       4.66 |  4.3% |   13.8 |    33.1 |
| tazama-ef-1            |       1.55 |  1.4% |   51.3 |    72.9 |
| tazama-postgres-1      |       0.14 |  0.1% |    1.7 |    10.8 |
| tazama-admin-service-1 |       0.00 |  0.0% |   38.6 |    76.4 |
| **33 rules combined**  |      57.26 | 52.8% |   1871 |    3092 |
| **total**              | **108.44** |       |        |         |

NATS per transaction: 83.9 msgs in, 83.9 out, 529.9 kB in, 529.9 kB out

### rate 65 txn/s

**core** — host busy 4.4%, host disk 108.01 kB written/txn


| container                                                     | CPU-ms/txn | share | mem MB | peak MB |
| ------------------------------------------------------------- | ---------: | ----: | -----: | ------: |
| tazamadb-postgres-1                                           |       8.24 | 93.0% | 7583.9 |  7585.6 |
| tazamadb-pgbouncer-1                                          |       0.62 |  7.0% |    2.5 |    13.5 |
| **total**                                                     |   **8.86** |       |        |         |
| **core3** — host busy 44.8%, host disk 187.13 kB written/txn |            |       |        |         |


| container                                                   | CPU-ms/txn | share | mem MB | peak MB |
| ----------------------------------------------------------- | ---------: | ----: | -----: | ------: |
| tazamadb-postgres-1                                         |      48.18 | 96.0% | 5383.1 |  5829.4 |
| tazamadb-pgbouncer-1                                        |       1.99 |  4.0% |    8.4 |    15.6 |
| **total**                                                   |  **50.17** |       |        |         |
| **core5** — host busy 32.8%, host disk 4.25 kB written/txn |            |       |        |         |


| container              | CPU-ms/txn | share | mem MB | peak MB |
| ---------------------- | ---------: | ----: | -----: | ------: |
| tazama-tadp-1          |      15.91 | 15.8% |  348.1 |   361.1 |
| tazama-ed-1            |      13.05 | 12.9% |  402.6 |   403.8 |
| tazama-nats-1          |       9.48 |  9.4% |   51.2 |    58.3 |
| tazama-tms-1           |       4.41 |  4.4% |  180.1 |   233.0 |
| tazama-valkey-1        |       4.33 |  4.3% |   15.7 |    33.1 |
| tazama-ef-1            |       1.53 |  1.5% |   53.3 |    72.9 |
| tazama-postgres-1      |       0.11 |  0.1% |    1.7 |    10.8 |
| tazama-admin-service-1 |       0.00 |  0.0% |   38.6 |    76.4 |
| **33 rules combined**  |      51.97 | 51.6% |   1894 |    3092 |
| **total**              | **100.79** |       |        |         |

NATS per transaction: 82.9 msgs in, 82.9 out, 528.3 kB in, 528.3 kB out

## Pipeline stages (p95, ms)


| rate | dataprep | event-director | typology | tadp |  sum | mean RT | unattributed |
| ---: | -------: | -------------: | -------: | ---: | ---: | ------: | -----------: |
|   50 |      5.6 |            1.0 |      0.9 |  7.7 | 15.2 |    58.0 |   42.8 (74%) |
|   65 |      6.1 |            1.0 |      2.4 |  9.5 | 19.0 |    82.0 |   63.0 (77%) |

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
