## Per-service milliseconds @ 6 txn/s

Round trip mean **65.5 ms**, completion **100.0 %**.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 9 % | █░░░░░░░░░ of 8 cores | 2.2 | | 132.73 |
| 33 rules (busiest: rule-007) | 2 % | ░░░░░░░░░░ of 33 cores | — | | 94.98 |
| TADProc | 8 % | █░░░░░░░░░ of 4 cores | 5.8 | | 58.81 |
| event-director | 4 % | ░░░░░░░░░░ of 4 cores | 2.1 | | 30.75 |
| Valkey | 16 % | ██░░░░░░░░ of 1 core | — | | 28.66 |
| PostgreSQL | — |   | — | | 24.36 |
| NATS | 10 % | █░░░░░░░░░ of 1 core | — | | 18.94 |
| TMS | 3 % | ░░░░░░░░░░ of 2 cores | 3.7 | | 10.33 |
| hasura | — |   | — | | 2.97 |
| postgres | — |   | — | | 2.81 |
| event-flow | 2 % | ░░░░░░░░░░ of 1 core | — | | 2.78 |
| pgadmin | — |   | — | | 0.11 |

Core host **17.1 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 10 % | 20 % | 29 % | 34 % |
| typology-proc | 8 cores | 9 % | 18 % | 25 % | 31 % |
| TADProc | 4 cores | 8 % | 15 % | 22 % | 29 % |
| Valkey **(single-threaded)** | 1 core | 16 % | 19 % | 23 % | 25 % |
| event-director | 4 cores | 4 % | 8 % | 11 % | 14 % |
| TMS | 2 cores | 3 % | 6 % | 7 % | 8 % |
| busiest rule | 1 core | 2 % | 4 % | 5 % | 7 % |
| event-flow | 1 core | 2 % | 3 % | 4 % | 6 % |
| *core host overall* | 16 cores | 17.1 % | 31.6 % | 42.7 % | 53.2 % |

| | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|
| round trip mean | 66 ms | 68 ms | 69 ms | 102 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % |
| SLA | ❌ | ❌ | ❌ | ❌ |

**No rate met the SLA.**

