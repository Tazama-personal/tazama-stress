## Per-service milliseconds @ 20 txn/s

Round trip mean **47.4 ms**, completion **100.0 %**.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 20 % | ██░░░░░░░░ of 8 cores | 1.2 | | 85.34 |
| 33 rules (busiest: rule-007) | 5 % | █░░░░░░░░░ of 33 cores | — | | 79.87 |
| TADProc | 13 % | █░░░░░░░░░ of 4 cores | 9.4 | | 26.76 |
| event-director | 11 % | █░░░░░░░░░ of 4 cores | 2.0 | | 24.08 |
| PostgreSQL | — |   | — | | 22.28 |
| NATS | 2 % | ░░░░░░░░░░ of 16 cores | — | | 12.88 |
| Valkey | 17 % | ██░░░░░░░░ of 1 core | — | | 9.28 |
| TMS | 6 % | █░░░░░░░░░ of 2 cores | 3.4 | | 6.16 |
| event-flow | 4 % | ░░░░░░░░░░ of 1 core | — | | 2.32 |
| postgres | — |   | — | | 0.71 |
| hasura | — |   | — | | 0.70 |

Core host **36.7 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **85.2 messages in / 85.2 out per transaction**, **532 KB in / 532 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 20/s |
|---|---:|---:|
| typology-proc | 8 cores | 20 % |
| Valkey **(single-threaded)** | 1 core | 17 % |
| TADProc | 4 cores | 13 % |
| event-director | 4 cores | 11 % |
| TMS | 2 cores | 6 % |
| busiest rule | 1 core | 5 % |
| event-flow | 1 core | 4 % |
| NATS | 16 cores | 2 % |
| *core host overall* | 16 cores | 36.7 % |

| | 20/s |
|---|---:|
| round trip mean | 47 ms |
| completion | 100.0 % |
| SLA | ✅ |

**Breaking point: above 20 txn/s.** At that rate the most loaded service is **typology-proc at 20 % of its assigned CPU**.

