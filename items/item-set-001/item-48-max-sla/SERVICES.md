## Per-service milliseconds @ 6 txn/s

Round trip mean **67.9 ms**, completion **100.0 %**, compared against `item-47-breaking-point` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 10 % | █░░░░░░░░░ of 8 cores | 2.5 | | 149.99 |
| 33 rules (busiest: rule-007) | 2 % | ░░░░░░░░░░ of 33 cores | — | | 91.63 |
| TADProc | 8 % | █░░░░░░░░░ of 4 cores | 5.7 | | 58.52 |
| event-director | 4 % | ░░░░░░░░░░ of 4 cores | 2.7 | | 30.94 |
| Valkey | 16 % | ██░░░░░░░░ of 1 core | — | | 28.70 |
| PostgreSQL | — |   | — | | 24.41 |
| NATS | 10 % | █░░░░░░░░░ of 1 core | — | | 17.83 |
| TMS | 3 % | ░░░░░░░░░░ of 2 cores | 4.0 | | 12.34 |
| event-flow | 2 % | ░░░░░░░░░░ of 1 core | — | | 2.74 |
| postgres | — |   | — | | 2.69 |
| hasura | — |   | — | | 2.45 |
| pgadmin | — |   | — | | 0.09 |

Core host **17.7 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 10 % | 20 % | 29 % | 36 % |
| typology-proc | 8 cores | 10 % | 19 % | 26 % | 32 % |
| TADProc | 4 cores | 8 % | 15 % | 23 % | 30 % |
| Valkey **(single-threaded)** | 1 core | 16 % | 20 % | 23 % | 26 % |
| event-director | 4 cores | 4 % | 8 % | 11 % | 15 % |
| TMS | 2 cores | 3 % | 5 % | 8 % | 10 % |
| busiest rule | 1 core | 2 % | 4 % | 5 % | 7 % |
| event-flow | 1 core | 2 % | 3 % | 4 % | 6 % |
| *core host overall* | 16 cores | 17.7 % | 32.1 % | 44.4 % | 55.6 % |

| | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|
| round trip mean | 68 ms | 68 ms | 70 ms | 100 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % |
| SLA | ❌ | ❌ | ❌ | ❌ |

**No rate met the SLA.**

