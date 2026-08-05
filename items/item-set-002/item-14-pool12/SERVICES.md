## Per-service milliseconds @ 30 txn/s

Round trip mean **178.3 ms**, completion **100.0 %**, compared against `item-12-choke` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| 33 rules (busiest: rule-007) | 11 % | █░░░░░░░░░ of 33 cores | — | | 120.55 +33% |
| typology-proc | 33 % | ███░░░░░░░ of 8 cores | 8.4 | +147% | 93.56 +2% |
| PostgreSQL | — |   | — | | 42.39 +68% |
| TADProc | 22 % | ██░░░░░░░░ of 4 cores | 51.4 | +64% | 30.30 +4% |
| event-director | 20 % | ██░░░░░░░░ of 4 cores | 2.4 | -4% | 27.95 +8% |
| NATS | 2 % | ░░░░░░░░░░ of 16 cores | — | | 12.61 · |
| TMS | 15 % | █░░░░░░░░░ of 2 cores | 10.0 | +35% | 10.43 +42% |
| Valkey | 23 % | ██░░░░░░░░ of 1 core | — | | 7.90 -2% |
| event-flow | 9 % | █░░░░░░░░░ of 1 core | — | | 3.21 +25% |
| postgres | — |   | — | | 0.53 · |
| hasura | — |   | — | | 0.49 · |

Core host **65.1 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **83.4 messages in / 83.4 out per transaction**, **529.3 KB in / 529.3 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 30/s | 36/s | 42/s |
|---|---:|---:|---:|---:|
| typology-proc | 8 cores | 33 % | 36 % | 34 % |
| event-director | 4 cores | 20 % | 23 % | 24 % |
| Valkey **(single-threaded)** | 1 core | 23 % | 25 % | 23 % |
| TADProc | 4 cores | 22 % | 25 % | 17 % |
| TMS | 2 cores | 15 % | 15 % | 14 % |
| busiest rule | 1 core | 11 % | 11 % | 14 % |
| event-flow | 1 core | 9 % | 8 % | 10 % |
| NATS | 16 cores | 2 % | 3 % | 3 % |
| *core host overall* | 16 cores | 65.1 % | 66.4 % | 67.6 % |

| | 30/s | 36/s | 42/s |
|---|---:|---:|---:|
| round trip mean | 178 ms | 128 ms | 39413 ms |
| completion | 100.0 % | 100.0 % | 97.1 % |
| SLA | ❌ | ❌ | ❌ |

**No rate met the SLA.**

