## Per-service milliseconds @ 12 txn/s

Round trip mean **61.8 ms**, completion **100.0 %**, compared against `item-04-stall-hunt` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 22 % | ██░░░░░░░░ of 8 cores | 2.5 | | 149.85 |
| 33 rules (busiest: rule-007) | 4 % | ░░░░░░░░░░ of 33 cores | — | | 96.81 |
| TADProc | 11 % | █░░░░░░░░░ of 4 cores | 6.3 | | 38.27 |
| event-director | 8 % | █░░░░░░░░░ of 4 cores | 2.3 | | 27.93 |
| PostgreSQL | — |   | — | | 22.40 |
| NATS | 20 % | ██░░░░░░░░ of 1 core | — | | 17.66 |
| Valkey | 15 % | ██░░░░░░░░ of 1 core | — | | 13.33 |
| TMS | 4 % | ░░░░░░░░░░ of 2 cores | 4.0 | | 7.10 |
| event-flow | 3 % | ░░░░░░░░░░ of 1 core | — | | 2.85 |
| postgres | — |   | — | | 1.25 |
| hasura | — |   | — | | 1.10 |
| pgadmin | — |   | — | | 0.06 |

Core host **32.6 % busy**, run queue **2**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **557.6 KB in / 557.6 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 12/s | 18/s |
|---|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 20 % | 30 % |
| typology-proc | 8 cores | 22 % | 27 % |
| Valkey **(single-threaded)** | 1 core | 15 % | 19 % |
| TADProc | 4 cores | 11 % | 16 % |
| event-director | 4 cores | 8 % | 11 % |
| TMS | 2 cores | 4 % | 6 % |
| busiest rule | 1 core | 4 % | 6 % |
| event-flow | 1 core | 3 % | 5 % |
| *core host overall* | 16 cores | 32.6 % | 43 % |

| | 12/s | 18/s |
|---|---:|---:|
| round trip mean | 62 ms | 63 ms |
| completion | 100.0 % | 100.0 % |
| SLA | ❌ | ❌ |

**No rate met the SLA.**

