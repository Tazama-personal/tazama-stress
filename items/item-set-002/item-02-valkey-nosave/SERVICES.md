## Per-service milliseconds @ 12 txn/s

Round trip mean **63.2 ms**, completion **100.0 %**, compared against `item-01-profile` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 18 % | ██░░░░░░░░ of 8 cores | 2.5 | -14% | 128.68 -3% |
| 33 rules (busiest: rule-007) | 4 % | ░░░░░░░░░░ of 33 cores | — | | 94.34 |
| TADProc | 15 % | ██░░░░░░░░ of 4 cores | 6.8 | +5% | 56.09 · |
| event-director | 8 % | █░░░░░░░░░ of 4 cores | 2.7 | +17% | 29.81 · |
| PostgreSQL | — |   | — | | 23.95 -10% |
| NATS | 20 % | ██░░░░░░░░ of 1 core | — | | 18.35 -2% |
| Valkey | 15 % | █░░░░░░░░░ of 1 core | — | | 13.65 -23% |
| TMS | 4 % | ░░░░░░░░░░ of 2 cores | 3.4 | -3% | 7.19 -30% |
| event-flow | 3 % | ░░░░░░░░░░ of 1 core | — | | 2.76 · |
| postgres | — |   | — | | 1.33 -4% |
| hasura | — |   | — | | 1.11 -15% |
| pgadmin | — |   | — | | 0.05 -17% |

Core host **30.2 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 10 % | 20 % | 27 % | 35 % |
| typology-proc | 8 cores | 10 % | 18 % | 24 % | 30 % |
| TADProc | 4 cores | 8 % | 15 % | 21 % | 28 % |
| Valkey **(single-threaded)** | 1 core | 11 % | 15 % | 17 % | 20 % |
| event-director | 4 cores | 4 % | 8 % | 11 % | 14 % |
| TMS | 2 cores | 2 % | 4 % | 8 % | 9 % |
| busiest rule | 1 core | 2 % | 4 % | 5 % | 7 % |
| event-flow | 1 core | 1 % | 3 % | 4 % | 5 % |
| *core host overall* | 16 cores | 16.7 % | 30.2 % | 40.6 % | 52.3 % |

| | 6/s | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|
| round trip mean | 63 ms | 63 ms | 66 ms | 81 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % |
| SLA | ✅ | ✅ | ❌ | ❌ |

**Breaking point: above 12 txn/s.** At that rate the most loaded service is **NATS at 20 % of its assigned CPU** — and it is single-threaded, so it cannot be given more.

