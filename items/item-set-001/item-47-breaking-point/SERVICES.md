## Per-service milliseconds @ 24 txn/s

Round trip mean **105.1 ms**, completion **100.0 %**, compared against `item-46-tms-response` at the same rate.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 33 % | ███░░░░░░░ of 8 cores | 7.8 | +81% | 118.19 +7% |
| 33 rules (busiest: rule-007) | 7 % | █░░░░░░░░░ of 33 cores | — | | 88.44 +3% |
| TADProc | 31 % | ███░░░░░░░ of 4 cores | 18.7 | +22% | 54.78 +7% |
| event-director | 15 % | █░░░░░░░░░ of 4 cores | 2.4 | +4% | 26.16 · |
| PostgreSQL | — |   | — | | 22.36 · |
| NATS | 36 % | ████░░░░░░ of 1 core | — | | 16.04 +5% |
| Valkey | 25 % | ███░░░░░░░ of 1 core | — | | 11.27 · |
| TMS | 12 % | █░░░░░░░░░ of 2 cores | 7.7 | +5% | 11.13 +8% |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.53 +2% |
| postgres | — |   | — | | 0.64 · |
| hasura | — |   | — | | 0.64 +23% |

Core host **55.7 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **729.9 KB in / 729.9 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

## Where it breaks — CPU utilisation of assigned cores

| service | assigned | 24/s | 30/s | 36/s | 42/s | 48/s |
|---|---:|---:|---:|---:|---:|---:|
| NATS **(single-threaded)** | 1 core | 36 % | 38 % | 40 % | 41 % | 40 % |
| typology-proc | 8 cores | 33 % | 36 % | 39 % | 39 % | 40 % |
| TADProc | 4 cores | 31 % | 35 % | 35 % | 36 % | 35 % |
| event-director | 4 cores | 15 % | 18 % | 21 % | 23 % | 28 % |
| Valkey **(single-threaded)** | 1 core | 25 % | 27 % | 22 % | 27 % | 26 % |
| TMS | 2 cores | 12 % | 14 % | 16 % | 18 % | 16 % |
| busiest rule | 1 core | 7 % | 8 % | 10 % | 12 % | 14 % |
| event-flow | 1 core | 6 % | 7 % | 8 % | 9 % | 10 % |
| *core host overall* | 16 cores | 55.7 % | 63 % | 68.4 % | 73.2 % | 76.9 % |

| | 24/s | 30/s | 36/s | 42/s | 48/s |
|---|---:|---:|---:|---:|---:|
| round trip mean | 105 ms | 786 ms | 7776 ms | 8455 ms | 8966 ms |
| completion | 100.0 % | 100.0 % | 100.0 % | 100.0 % | 68.0 % |
| SLA | ✅ | ❌ | ❌ | ❌ | ❌ |

**Breaking point: above 24 txn/s.** At that rate the most loaded service is **NATS at 36 % of its assigned CPU** — and it is single-threaded, so it cannot be given more.

