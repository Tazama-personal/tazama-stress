## Per-service milliseconds @ 60 txn/s

Round trip mean **6924.1 ms**, completion **53.7 %**, compared against `item-12-choke` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| 33 rules (busiest: rule-010) | 14 % | █░░░░░░░░░ of 33 cores | — | | 130.15 |
| PostgreSQL | — |   | — | | 53.70 |
| event-director | 30 % | ███░░░░░░░ of 4 cores | 3.1 | | 38.95 |
| NATS | 3 % | ░░░░░░░░░░ of 16 cores | — | | 13.38 |
| Valkey | 22 % | ██░░░░░░░░ of 1 core | — | | 7.10 |
| event-flow | 11 % | █░░░░░░░░░ of 1 core | — | | 3.70 |
| hasura | — |   | — | | 0.41 |
| postgres | — |   | — | | 0.38 |

Core host **79.5 % busy**, run queue **2**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **139.3 messages in / 135.4 out per transaction**, **912.2 KB in / 889.1 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 60/s | 72/s |
|---|---:|---:|---:|
| typology-proc | 8 cores | — | 44 % |
| event-director | 4 cores | 30 % | 31 % |
| TMS | 2 cores | — | 24 % |
| busiest rule | 1 core | 14 % | 21 % |
| Valkey **(single-threaded)** | 1 core | 22 % | 20 % |
| TADProc | 4 cores | — | 19 % |
| event-flow | 1 core | 11 % | 13 % |
| NATS | 16 cores | 3 % | 3 % |
| *core host overall* | 16 cores | 79.5 % | 86.3 % |

| | 60/s | 72/s |
|---|---:|---:|
| round trip mean | 6924 ms | 9754 ms |
| completion | 53.7 % | 25.0 % |
| SLA | ❌ | ❌ |

**No rate met the SLA.**

