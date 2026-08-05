## Per-service milliseconds @ 26 txn/s

Round trip mean **62.2 ms**, completion **100.0 %**, compared against `item-10-max-tps` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 28 % | ███░░░░░░░ of 8 cores | 1.7 | -6% | 90.97 -5% |
| 33 rules (busiest: rule-007) | 8 % | █░░░░░░░░░ of 33 cores | — | | 88.26 · |
| TADProc | 18 % | ██░░░░░░░░ of 4 cores | 20.9 | -11% | 28.55 -4% |
| PostgreSQL | — |   | — | | 27.02 +8% |
| event-director | 16 % | ██░░░░░░░░ of 4 cores | 2.3 | · | 25.11 -2% |
| NATS | 2 % | ░░░░░░░░░░ of 16 cores | — | | 13.28 -3% |
| Valkey | 21 % | ██░░░░░░░░ of 1 core | — | | 8.51 -3% |
| TMS | 11 % | █░░░░░░░░░ of 2 cores | 5.4 | -18% | 8.51 +11% |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.55 -3% |
| postgres | — |   | — | | 0.57 · |
| hasura | — |   | — | | 0.55 -7% |

Core host **50.6 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **84.6 messages in / 84.6 out per transaction**, **531 KB in / 531 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 26/s |
|---|---:|---:|
| typology-proc | 8 cores | 28 % |
| Valkey **(single-threaded)** | 1 core | 21 % |
| TADProc | 4 cores | 18 % |
| event-director | 4 cores | 16 % |
| TMS | 2 cores | 11 % |
| busiest rule | 1 core | 8 % |
| event-flow | 1 core | 6 % |
| NATS | 16 cores | 2 % |
| *core host overall* | 16 cores | 50.6 % |

| | 26/s |
|---|---:|
| round trip mean | 62 ms |
| completion | 100.0 % |
| SLA | ✅ |

**Breaking point: above 26 txn/s.** At that rate the most loaded service is **typology-proc at 28 % of its assigned CPU**.

