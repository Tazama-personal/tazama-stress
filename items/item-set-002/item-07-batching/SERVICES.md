## Per-service milliseconds @ 18 txn/s

Round trip mean **57.9 ms**, completion **100.0 %**, compared against `item-06-p99-ceiling` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 24 % | ██░░░░░░░░ of 8 cores | 1.9 | · | 110.43 -10% |
| 33 rules (busiest: rule-007) | 5 % | █░░░░░░░░░ of 33 cores | — | | 86.96 -5% |
| TADProc | 14 % | █░░░░░░░░░ of 4 cores | 15.3 | +101% | 31.78 -16% |
| event-director | 11 % | █░░░░░░░░░ of 4 cores | 2.2 | -8% | 26.23 -4% |
| PostgreSQL | — |   | — | | 22.53 · |
| NATS | 24 % | ██░░░░░░░░ of 1 core | — | | 13.74 -23% |
| Valkey | 17 % | ██░░░░░░░░ of 1 core | — | | 10.00 -10% |
| TMS | 8 % | █░░░░░░░░░ of 2 cores | 4.6 | +5% | 8.82 -3% |
| event-flow | 4 % | ░░░░░░░░░░ of 1 core | — | | 2.56 -5% |
| postgres | — |   | — | | 0.83 -7% |
| hasura | — |   | — | | 0.75 -17% |

Core host **38.8 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **84.9 messages in / 84.9 out per transaction**, **531.6 KB in / 531.6 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 18/s | 24/s | 30/s |
|---|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 24 % | 32 % | 36 % |
| typology-proc | 8 cores | 24 % | 28 % | 33 % |
| Valkey **(single-threaded)** | 1 core | 17 % | 21 % | 23 % |
| TADProc | 4 cores | 14 % | 18 % | 22 % |
| event-director | 4 cores | 11 % | 15 % | 19 % |
| TMS | 2 cores | 8 % | 10 % | 11 % |
| busiest rule | 1 core | 5 % | 7 % | 11 % |
| event-flow | 1 core | 4 % | 6 % | 7 % |
| *core host overall* | 16 cores | 38.8 % | 49.7 % | 59.1 % |

| | 18/s | 24/s | 30/s |
|---|---:|---:|---:|
| round trip mean | 58 ms | 69 ms | 90 ms |
| completion | 100.0 % | 100.0 % | 100.0 % |
| SLA | ✅ | ❌ | ❌ |

**Breaking point: above 18 txn/s.** At that rate the most loaded service is **typology-proc at 24 % of its assigned CPU**.

