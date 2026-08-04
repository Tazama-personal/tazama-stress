## Per-service milliseconds @ 18 txn/s

Round trip mean **59.4 ms**, completion **100.0 %**, compared against `item-05-tp-slim` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 26 % | ███░░░░░░░ of 8 cores | 1.9 | -10% | 122.76 · |
| 33 rules (busiest: rule-007) | 6 % | █░░░░░░░░░ of 33 cores | — | | 91.19 · |
| TADProc | 16 % | ██░░░░░░░░ of 4 cores | 7.6 | -23% | 37.92 · |
| event-director | 12 % | █░░░░░░░░░ of 4 cores | 2.4 | +4% | 27.22 +4% |
| PostgreSQL | — |   | — | | 22.26 -18% |
| NATS | 31 % | ███░░░░░░░ of 1 core | — | | 17.74 +3% |
| Valkey | 19 % | ██░░░░░░░░ of 1 core | — | | 11.13 · |
| TMS | 8 % | █░░░░░░░░░ of 2 cores | 4.4 | -12% | 9.08 +27% |
| event-flow | 5 % | ░░░░░░░░░░ of 1 core | — | | 2.70 · |
| hasura | — |   | — | | 0.90 +14% |
| postgres | — |   | — | | 0.89 -8% |

Core host **43.4 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **557.6 KB in / 557.6 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 18/s | 24/s | 30/s | 36/s |
|---|---:|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 31 % | 38 % | 41 % | 41 % |
| typology-proc | 8 cores | 26 % | 34 % | 38 % | 41 % |
| TADProc | 4 cores | 16 % | 23 % | 26 % | 27 % |
| Valkey **(single-threaded)** | 1 core | 19 % | 23 % | 24 % | 24 % |
| event-director | 4 cores | 12 % | 16 % | 19 % | 23 % |
| TMS | 2 cores | 8 % | 9 % | 11 % | 12 % |
| busiest rule | 1 core | 6 % | 8 % | 10 % | 12 % |
| event-flow | 1 core | 5 % | 6 % | 7 % | 8 % |
| *core host overall* | 16 cores | 43.4 % | 56.6 % | 64 % | 69.7 % |

| | 18/s | 24/s | 30/s | 36/s |
|---|---:|---:|---:|---:|
| round trip mean | 59 ms | 92 ms | 187 ms | 473 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % |
| SLA | ✅ | ❌ | ❌ | ❌ |

**Breaking point: above 18 txn/s.** At that rate the most loaded service is **NATS at 31 % of its assigned CPU** — and it is single-threaded, so it cannot be given more.

