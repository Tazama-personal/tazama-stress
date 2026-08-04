## Per-service milliseconds @ 24 txn/s

Round trip mean **109.9 ms**, completion **100.0 %**.

| service | CPU used | of assigned | stage ms (p95) | vs base | CPU ms/txn |
|---|---:|:--|---:|---:|---:|
| typology-proc | 36 % | ████░░░░░░ of 8 cores | 10.3 | | 120.69 |
| 33 rules (busiest: rule-007) | 7 % | █░░░░░░░░░ of 33 cores | — | | 88.23 |
| TADProc | 32 % | ███░░░░░░░ of 4 cores | 17.8 | | 53.89 |
| event-director | 17 % | ██░░░░░░░░ of 4 cores | 2.6 | | 27.57 |
| PostgreSQL | — |   | — | | 22.40 |
| NATS | 37 % | ████░░░░░░ of 1 core | — | | 15.40 |
| Valkey | 29 % | ███░░░░░░░ of 1 core | — | | 11.95 |
| TMS | 13 % | █░░░░░░░░░ of 2 cores | 6.6 | | 11.22 |
| event-flow | 6 % | █░░░░░░░░░ of 1 core | — | | 2.55 |
| hasura | — |   | — | | 0.61 |
| postgres | — |   | — | | 0.58 |

Core host **53.8 % busy**, run queue **1**. A high run queue with spare CPU means queueing, not saturation.

NATS carried **101 messages in / 101 out per transaction**, **730 KB in / 730 KB out**. Every one of those bytes is encoded once and decoded once by services on the path, so this is the cause behind the CPU column.

