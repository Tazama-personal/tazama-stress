## Per-service milliseconds @ 30 txn/s

Round trip mean **81.4 ms**, completion **100.0 %**, compared against `item-11-pgss` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 33 % | ███░░░░░░░ of 8 cores | 3.4 | | 91.63 |
| 33 rules (busiest: rule-007) | 9 % | █░░░░░░░░░ of 33 cores | — | | 90.45 |
| TADProc | 21 % | ██░░░░░░░░ of 4 cores | 31.4 | | 29.03 |
| event-director | 19 % | ██░░░░░░░░ of 4 cores | 2.5 | | 25.89 |
| PostgreSQL | — |   | — | | 25.21 |
| NATS | 2 % | ░░░░░░░░░░ of 16 cores | — | | 12.79 |
| Valkey | 23 % | ██░░░░░░░░ of 1 core | — | | 8.07 |
| TMS | 11 % | █░░░░░░░░░ of 2 cores | 7.4 | | 7.34 |
| event-flow | 7 % | █░░░░░░░░░ of 1 core | — | | 2.57 |
| postgres | — |   | — | | 0.52 |
| hasura | — |   | — | | 0.49 |

Core host **58 % busy**, run queue **2**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **83.9 messages in / 83.9 out per transaction**, **529.8 KB in / 529.8 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 30/s | 36/s | 42/s | 48/s |
|---|---:|---:|---:|---:|---:|
| typology-proc | 8 cores | 33 % | 37 % | 38 % | 38 % |
| event-director | 4 cores | 19 % | 22 % | 25 % | 27 % |
| TADProc | 4 cores | 21 % | 24 % | 25 % | 26 % |
| Valkey **(single-threaded)** | 1 core | 23 % | 24 % | 25 % | 25 % |
| busiest rule | 1 core | 9 % | 11 % | 14 % | 17 % |
| TMS | 2 cores | 11 % | 13 % | 17 % | 17 % |
| event-flow | 1 core | 7 % | 9 % | 10 % | 11 % |
| NATS | 16 cores | 2 % | 2 % | 3 % | 3 % |
| *core host overall* | 16 cores | 58 % | 66.8 % | 71.3 % | 76 % |

| | 30/s | 36/s | 42/s | 48/s |
|---|---:|---:|---:|---:|
| round trip mean | 81 ms | 261 ms | 1328 ms | 7957 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % |
| SLA | ❌ | ❌ | ❌ | ❌ |

**No rate met the SLA.**

