## Per-service milliseconds @ 24 txn/s

Round trip mean **62.9 ms**, completion **100.0 %**, compared against `item-07-batching` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 28 % | ███░░░░░░░ of 8 cores | 1.7 | -15% | 97.83 · |
| 33 rules (busiest: rule-054) | 9 % | █░░░░░░░░░ of 33 cores | — | | 87.57 |
| TADProc | 18 % | ██░░░░░░░░ of 4 cores | 20.7 | -12% | 30.83 · |
| event-director | 15 % | ██░░░░░░░░ of 4 cores | 2.3 | · | 26.21 · |
| PostgreSQL | — |   | — | | 23.30 -27% |
| NATS | 32 % | ███░░░░░░░ of 1 core | — | | 14.10 · |
| Valkey | 22 % | ██░░░░░░░░ of 1 core | — | | 9.45 · |
| TMS | 10 % | █░░░░░░░░░ of 2 cores | 5.7 | -11% | 8.56 · |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.55 · |
| postgres | — |   | — | | 0.71 +6% |
| hasura | — |   | — | | 0.62 -6% |

Core host **49.4 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **84.6 messages in / 84.6 out per transaction**, **531 KB in / 531 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 24/s | 30/s |
|---|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 32 % | 37 % |
| typology-proc | 8 cores | 28 % | 32 % |
| Valkey **(single-threaded)** | 1 core | 22 % | 23 % |
| TADProc | 4 cores | 18 % | 21 % |
| event-director | 4 cores | 15 % | 18 % |
| TMS | 2 cores | 10 % | 10 % |
| busiest rule | 1 core | 9 % | 9 % |
| event-flow | 1 core | 6 % | 7 % |
| *core host overall* | 16 cores | 49.4 % | 57.2 % |

| | 24/s | 30/s |
|---|---:|---:|
| round trip mean | 63 ms | 77 ms |
| completion | 100.0 % | 100.0 % |
| SLA | ✅ | ❌ |

**Breaking point: above 24 txn/s.** At that rate the most loaded service is **NATS at 32 % of its assigned CPU** — and it is single-threaded, so it cannot be given more.

