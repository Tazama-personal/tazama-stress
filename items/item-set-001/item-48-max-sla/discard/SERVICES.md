## Per-service milliseconds @ 12 txn/s

Round trip mean **77.5 ms**, completion **100.0 %**.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 23 % | ██░░░░░░░░ of 8 cores | 3.9 | | 174.56 |
| 33 rules (busiest: rule-007) | 4 % | ░░░░░░░░░░ of 33 cores | — | | 95.15 |
| TADProc | 17 % | ██░░░░░░░░ of 4 cores | 7.2 | | 63.06 |
| event-director | 8 % | █░░░░░░░░░ of 4 cores | 3.1 | | 31.26 |
| PostgreSQL | — |   | — | | 23.29 |
| Valkey | 22 % | ██░░░░░░░░ of 1 core | — | | 20.85 |
| NATS | 20 % | ██░░░░░░░░ of 1 core | — | | 18.49 |
| TMS | 7 % | █░░░░░░░░░ of 2 cores | 4.5 | | 12.85 |
| event-flow | 3 % | ░░░░░░░░░░ of 1 core | — | | 2.79 |
| hasura | — |   | — | | 1.28 |
| postgres | — |   | — | | 1.24 |
| pgadmin | — |   | — | | 0.05 |

Core host **34.7 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 12/s |
|---|---:|---:|
| typology-proc | 8 cores | 23 % |
| Valkey **(single-threaded)** | 1 core | 22 % |
| NATS **(single-threaded)** | 1 core | 20 % |
| TADProc | 4 cores | 17 % |
| event-director | 4 cores | 8 % |
| TMS | 2 cores | 7 % |
| busiest rule | 1 core | 4 % |
| event-flow | 1 core | 3 % |
| *core host overall* | 16 cores | 34.7 % |

| | 12/s |
|---|---:|
| round trip mean | 78 ms |
| completion | 100.0 % |
| SLA | ❌ |

**No rate met the SLA.**

