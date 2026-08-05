## Per-service milliseconds @ 26 txn/s

Round trip mean **65.7 ms**, completion **100.0 %**, compared against `item-08-confirm24` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 30 % | ███░░░░░░░ of 8 cores | 1.8 | | 95.77 |
| 33 rules (busiest: rule-007) | 8 % | █░░░░░░░░░ of 33 cores | — | | 89.39 |
| TADProc | 19 % | ██░░░░░░░░ of 4 cores | 23.4 | | 29.70 |
| event-director | 16 % | ██░░░░░░░░ of 4 cores | 2.3 | | 25.73 |
| PostgreSQL | — |   | — | | 25.11 |
| NATS | 2 % | ░░░░░░░░░░ of 16 cores | — | | 13.63 |
| Valkey | 22 % | ██░░░░░░░░ of 1 core | — | | 8.78 |
| TMS | 10 % | █░░░░░░░░░ of 2 cores | 6.6 | | 7.65 |
| event-flow | 7 % | █░░░░░░░░░ of 1 core | — | | 2.62 |
| hasura | — |   | — | | 0.59 |
| postgres | — |   | — | | 0.58 |

Core host **52.3 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **84.3 messages in / 84.3 out per transaction**, **530.6 KB in / 530.6 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 26/s | 28/s |
|---|---:|---:|---:|
| typology-proc | 8 cores | 30 % | 32 % |
| Valkey **(single-threaded)** | 1 core | 22 % | 23 % |
| TADProc | 4 cores | 19 % | 21 % |
| event-director | 4 cores | 16 % | 18 % |
| TMS | 2 cores | 10 % | 10 % |
| busiest rule | 1 core | 8 % | 9 % |
| event-flow | 1 core | 7 % | 7 % |
| NATS | 16 cores | 2 % | 2 % |
| *core host overall* | 16 cores | 52.3 % | 56.7 % |

| | 26/s | 28/s |
|---|---:|---:|
| round trip mean | 66 ms | 82 ms |
| completion | 100.0 % | 100.0 % |
| SLA | ✅ | ❌ |

**Breaking point: above 26 txn/s.** At that rate the most loaded service is **typology-proc at 30 % of its assigned CPU**.

