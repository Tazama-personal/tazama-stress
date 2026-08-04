## Per-service milliseconds @ 12 txn/s

Round trip mean **65.2 ms**, completion **100.0 %**.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 19 % | ██░░░░░░░░ of 8 cores | 2.4 | | 144.33 |
| 33 rules (busiest: rule-017) | 4 % | ░░░░░░░░░░ of 33 cores | — | | 100.85 |
| TADProc | 14 % | █░░░░░░░░░ of 4 cores | 5.8 | | 55.13 |
| event-director | 8 % | █░░░░░░░░░ of 4 cores | 2.6 | | 29.95 |
| PostgreSQL | — |   | — | | 22.79 |
| Valkey | 21 % | ██░░░░░░░░ of 1 core | — | | 20.02 |
| NATS | 19 % | ██░░░░░░░░ of 1 core | — | | 18.53 |
| TMS | 6 % | █░░░░░░░░░ of 2 cores | 4.0 | | 11.67 |
| event-flow | 3 % | ░░░░░░░░░░ of 1 core | — | | 2.73 |
| postgres | — |   | — | | 1.49 |
| hasura | — |   | — | | 1.30 |
| pgadmin | — |   | — | | 0.06 |

Core host **31.1 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 12/s |
|---|---:|---:|
| Valkey **(single-threaded)** | 1 core | 21 % |
| NATS **(single-threaded)** | 1 core | 19 % |
| typology-proc | 8 cores | 19 % |
| TADProc | 4 cores | 14 % |
| event-director | 4 cores | 8 % |
| TMS | 2 cores | 6 % |
| busiest rule | 1 core | 4 % |
| event-flow | 1 core | 3 % |
| *core host overall* | 16 cores | 31.1 % |

| | 12/s |
|---|---:|
| round trip mean | 65 ms |
| completion | 100.0 % |
| SLA | ❌ |

**No rate met the SLA.**

