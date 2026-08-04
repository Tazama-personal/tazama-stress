## Per-service milliseconds @ 18 txn/s

Round trip mean **63.1 ms**, completion **100.0 %**, compared against `item-03-confirm` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 25 % | ███░░░░░░░ of 8 cores | 2.6 | -32% | 116.51 -5% |
| 33 rules (busiest: rule-007) | 5 % | █░░░░░░░░░ of 33 cores | — | | 87.58 |
| TADProc | 22 % | ██░░░░░░░░ of 4 cores | 8.6 | -3% | 51.07 -6% |
| event-director | 11 % | █░░░░░░░░░ of 4 cores | 2.4 | +9% | 25.41 -5% |
| PostgreSQL | — |   | — | | 22.75 -7% |
| NATS | 30 % | ███░░░░░░░ of 1 core | — | | 17.68 · |
| Valkey | 18 % | ██░░░░░░░░ of 1 core | — | | 10.74 · |
| TMS | 6 % | █░░░░░░░░░ of 2 cores | 4.0 | -7% | 6.84 -6% |
| event-flow | 5 % | ░░░░░░░░░░ of 1 core | — | | 2.64 · |
| postgres | — |   | — | | 0.91 -8% |
| hasura | — |   | — | | 0.77 -15% |

Core host **42.7 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 18/s |
|---|---:|---:|
| NATS **(single-threaded)** | 1 core | 30 % |
| typology-proc | 8 cores | 25 % |
| TADProc | 4 cores | 22 % |
| Valkey **(single-threaded)** | 1 core | 18 % |
| event-director | 4 cores | 11 % |
| TMS | 2 cores | 6 % |
| busiest rule | 1 core | 5 % |
| event-flow | 1 core | 5 % |
| *core host overall* | 16 cores | 42.7 % |

| | 18/s |
|---|---:|
| round trip mean | 63 ms |
| completion | 100.0 % |
| SLA | ❌ |

**No rate met the SLA.**

