## Per-service milliseconds @ 12 txn/s

Round trip mean **64.4 ms**, completion **100.0 %**, compared against `item-02-valkey-nosave` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 18 % | ██░░░░░░░░ of 8 cores | 2.3 | -8% | 129.60 · |
| 33 rules (busiest: rule-007) | 3 % | ░░░░░░░░░░ of 33 cores | — | | 91.99 -2% |
| TADProc | 15 % | █░░░░░░░░░ of 4 cores | 6.6 | -3% | 54.69 -2% |
| event-director | 8 % | █░░░░░░░░░ of 4 cores | 2.4 | -11% | 30.18 · |
| PostgreSQL | — |   | — | | 22.20 -7% |
| NATS | 20 % | ██░░░░░░░░ of 1 core | — | | 18.19 · |
| Valkey | 15 % | █░░░░░░░░░ of 1 core | — | | 13.53 · |
| TMS | 5 % | ░░░░░░░░░░ of 2 cores | 3.4 | · | 8.83 +23% |
| event-flow | 3 % | ░░░░░░░░░░ of 1 core | — | | 2.68 -3% |
| postgres | — |   | — | | 1.45 +9% |
| hasura | — |   | — | | 1.28 +15% |
| pgadmin | — |   | — | | 0.05 · |

Core host **30.2 % busy**, run queue **2**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 12/s | 18/s | 24/s |
|---|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 20 % | 29 % | 35 % |
| typology-proc | 8 cores | 18 % | 25 % | 31 % |
| TADProc | 4 cores | 15 % | 22 % | 29 % |
| Valkey **(single-threaded)** | 1 core | 15 % | 18 % | 21 % |
| event-director | 4 cores | 8 % | 11 % | 14 % |
| TMS | 2 cores | 5 % | 6 % | 8 % |
| busiest rule | 1 core | 3 % | 5 % | 7 % |
| event-flow | 1 core | 3 % | 4 % | 6 % |
| *core host overall* | 16 cores | 30.2 % | 42.6 % | 53.8 % |

| | 12/s | 18/s | 24/s |
|---|---:|---:|---:|
| round trip mean | 64 ms | 74 ms | 115 ms |
| completion | 100.0 % | 100.0 % | 100.0 % |
| SLA | ✅ | ❌ | ❌ |

**Breaking point: above 12 txn/s.** At that rate the most loaded service is **NATS at 20 % of its assigned CPU** — and it is single-threaded, so it cannot be given more.

